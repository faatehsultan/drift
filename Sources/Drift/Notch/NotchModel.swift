import SwiftUI
import Combine
import WebKit
import ServiceManagement

enum NotchState: Equatable { case collapsed, peek, expanded }

enum PeekKind: Equatable {
    case track
    case charging(Int)
    case tray(Int)
    case timer(String)
    case meeting(String)
    case world
}

/// What the collapsed notch shows on its sides, highest priority first.
enum LiveActivity: Equatable {
    case idle, agent, timer, meeting(CalEvent), music, world, flash(Flash)
}

/// A brief message shown inside the collapsed notch: one text each side of the hardware notch.
struct Flash: Equatable {
    var left: String
    var right: String
    var ok = true
    var symbol = "globe"
    var tint: Color?
}

enum MediaSource: Equatable { case drift, external }

enum Anim {
    static let morph = Animation.spring(response: 0.44, dampingFraction: 0.8)
    static let tab = Animation.spring(response: 0.34, dampingFraction: 0.88)
    static let quick = Animation.easeOut(duration: 0.16)
}

/// All notch UI state, plus every feature model.
@MainActor
final class NotchModel: ObservableObject {
    static let panelWidth: CGFloat = 520

    @Published var state: NotchState = .collapsed
    @Published var peekKind: PeekKind = .track
    @Published var section: NotchSection = .home
    @Published var tab: MusicTab = .player
    @Published var tool: ToolKind = .notes
    @Published var pinned = false
    /// Clocks shown on the sides of the collapsed notch, until dismissed.
    @Published var inNotchClocks = false
    @Published var flash: Flash?
    @Published var notchSize = CGSize(width: 185, height: 32)
    @Published var hasNotch = true

    @Published var query = ""
    @Published var suggestions: [String] = []
    @Published var recent: [String] = []
    @Published var showingResults = false
    @Published var filter: SearchFilter = .top
    @Published var results = SearchResults.empty
    @Published var searching = false
    @Published var searchError: String?
    @Published var focusSearchToken = 0

    @Published var searchRoute: [Route] = []
    @Published var homeRoute: [Route] = []

    @Published var home: [Shelf] = []
    @Published var homeLoading = false
    @Published var homeError: String?

    @Published var signedIn = false
    @Published var showSignIn = true
    @Published var hideInFullscreen = true {
        didSet {
            UserDefaults.standard.set(hideInFullscreen, forKey: "hideInFullscreen")
            onFullscreenSettingChanged()
        }
    }

    let player: PlayerModel
    let settings = AppSettings.shared
    let calendar = CalendarModel()
    let tray = TrayModel()
    let notes = NotesModel()
    let todos = TodoModel()
    let timer = TimerModel()
    let clipboard = ClipboardModel()
    let shortcuts = ShortcutsModel()
    let battery = BatteryModel()
    let agent = AgentModel()
    let lyrics = LyricsModel()
    let external = ExternalMediaModel()
    lazy var earbuds = EarbudsModel(settings: settings)

    var openSignInWindow: () -> Void = {}
    var openSettings: () -> Void = {}
    var checkForUpdates: () -> Void = {}
    var onFullscreenSettingChanged: () -> Void = {}

    private var cancellables = Set<AnyCancellable>()
    private var peekTask: Task<Void, Never>?
    private var worldTask: Task<Void, Never>?
    private var flashTask: Task<Void, Never>?
    private var suggestTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private var suppressQueryChange = false
    private var agentPinned = false
    private var detailCache: [Route: DetailModel] = [:]

    init(player: PlayerModel) {
        self.player = player
        let d = UserDefaults.standard
        recent = d.stringArray(forKey: "recentSearches") ?? []
        showSignIn = !d.bool(forKey: "skippedSignIn")
        hideInFullscreen = (d.object(forKey: "hideInFullscreen") as? Bool) ?? true
        section = settings.visibleSections.first ?? .music
        tool = settings.visibleTools.first ?? .notes

        player.trackChanged.sink { [weak self] t in
            guard let self = self else { return }
            self.lyrics.load(for: t)
            if self.settings.isOn(.trackPeek) { self.peek(.track) }
        }.store(in: &cancellables)

        // Things that change the notch's size or live activity.
        player.$index.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
        settings.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
        timer.$active.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
        calendar.$tick.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
        calendar.$events.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
        tray.$items.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
        tray.$showPocket.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
        agent.$pending.sink { [weak self] p in self?.agentChanged(p) }.store(in: &cancellables)

        battery.onPluggedIn = { [weak self] pct in
            guard let self = self, self.settings.isOn(.charging) else { return }
            self.peek(.charging(pct))
        }
        tray.onAdded = { [weak self] n in self?.trayAdded(n) }
        timer.onFinish = { [weak self] msg in
            guard let self = self, self.settings.isOn(.timer) else { return }
            self.peek(.timer(msg))
        }
        calendar.onMeetingSoon = { [weak self] e in
            guard let self = self, self.settings.isOn(.meetings) else { return }
            self.peek(.meeting(e.title))
        }

        clipboard.closeNotch = { [weak self] in self?.collapse() }
        $query.dropFirst().removeDuplicates().sink { [weak self] q in self?.queryChanged(q) }.store(in: &cancellables)
        agent.start()
        setUpExternalMedia()
    }

    var needsSignIn: Bool { showSignIn && !signedIn }
    var showingApproval: Bool { settings.isOn(.agents) && !agent.pending.isEmpty }
    var currentMusicTab: MusicTab { settings.visibleMusicTabs.contains(tab) ? tab : .player }

    var liveActivity: LiveActivity {
        if showingApproval { return .agent }
        if let f = flash, state == .collapsed { return .flash(f) }
        if inNotchClocks && state == .collapsed { return .world }
        if settings.isOn(.timer) && timer.active { return .timer }
        if settings.isOn(.meetings), let e = calendar.imminent { return .meeting(e) }
        if settings.isOn(.music) && activeSource != nil { return .music }
        return .idle
    }

    // MARK: Which player is in control

    /// What another app is playing, unless it's really Drift's own player showing up in Now Playing.
    var externalInfo: ExternalInfo? {
        guard settings.externalMedia, let e = external.info else { return nil }
        if let t = player.current, t.title == e.title, player.isPlaying { return nil }
        return e
    }

    /// Drift's own player wins whenever it's playing. Another app takes over only while
    /// Drift is silent; when both are paused, Drift stays in front if it has a track.
    var activeSource: MediaSource? {
        let ext = externalInfo
        if player.current != nil && player.isPlaying { return .drift }
        if let e = ext, e.playing { return .external }
        if player.current != nil { return .drift }
        if ext != nil { return .external }
        return nil
    }

    var nowTitle: String? {
        switch activeSource {
        case .drift: return player.current?.title
        case .external: return externalInfo?.title
        case nil: return nil
        }
    }

    var nowArtist: String {
        switch activeSource {
        case .drift: return player.current?.artist ?? ""
        case .external: return externalInfo?.artist ?? ""
        case nil: return ""
        }
    }

    var nowIsPlaying: Bool {
        switch activeSource {
        case .drift: return player.isPlaying
        case .external: return externalInfo?.playing ?? false
        case nil: return false
        }
    }

    var nowAccent: Color { activeSource == .external ? external.accent : player.accent }

    func mediaToggle() {
        if activeSource == .external { external.togglePlay() } else { player.togglePlay() }
    }

    func mediaNext() {
        if activeSource == .external { external.next() } else { player.next() }
    }

    func mediaPrevious() {
        if activeSource == .external { external.previous() } else { player.previous() }
    }

    private func setUpExternalMedia() {
        player.$isPlaying.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
        external.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
        settings.$externalMedia.dropFirst().removeDuplicates().sink { [weak self] on in
            if on { self?.external.start() } else { self?.external.stop() }
        }.store(in: &cancellables)

        // One thing at a time: Drift starting pauses the other app...
        player.willStartPlaying = { [weak self] in
            guard let self = self, self.settings.exclusiveAudio, let e = self.externalInfo, e.playing else { return }
            self.external.pauseForDrift()
        }
        // ...and another app starting pauses Drift.
        external.onStartedPlaying = { [weak self] in
            guard let self = self, self.settings.exclusiveAudio, self.player.isPlaying, self.externalInfo != nil else { return }
            self.player.pauseForOtherAudio()
        }
        external.onTrackChanged = { [weak self] in
            guard let self = self, self.settings.isOn(.trackPeek), self.activeSource == .external else { return }
            self.peek(.track)
        }
        if settings.externalMedia { external.start() }
    }

    static let worldCell: CGFloat = 78
    static let flashSide: CGFloat = 116

    /// Width of the collapsed notch while it shows clocks: the same height, widened on both sides.
    var worldWidth: CGFloat {
        let n = settings.notchZones.count
        guard hasNotch else { return CGFloat(n) * Self.worldCell + 28 }
        let side = CGFloat(max((n + 1) / 2, n / 2)) * Self.worldCell + 20
        return notchSize.width + side * 2
    }

    /// Size of the black shape (without the top flares) for the current state.
    var size: CGSize {
        let n = notchSize
        let w = Self.panelWidth
        switch state {
        case .collapsed:
            if case .flash = liveActivity { return CGSize(width: hasNotch ? n.width + Self.flashSide * 2 : Self.flashSide * 2, height: n.height) }
            if liveActivity == .world { return CGSize(width: worldWidth, height: n.height) }
            return liveActivity == .idle ? n : CGSize(width: n.width + 96, height: n.height)
        case .peek:
            if peekKind == .world { return CGSize(width: 460, height: n.height + 70) }
            return CGSize(width: max(n.width + 170, 350), height: n.height + 60)
        case .expanded:
            if showingApproval { return CGSize(width: w, height: n.height + 206) }
            switch section {
            case .home:
                return CGSize(width: w, height: n.height + 262)
            case .music:
                if needsSignIn { return CGSize(width: w, height: n.height + 200) }
                if currentMusicTab == .player { return CGSize(width: w, height: n.height + (activeSource == nil ? 170 : 196)) }
                return CGSize(width: w, height: n.height + 380)
            case .tray:
                return CGSize(width: w, height: n.height + (tray.visibleItems.isEmpty ? 176 : 216))
            case .calendar:
                return CGSize(width: w, height: n.height + 300)
            case .tools:
                return CGSize(width: w, height: n.height + 320)
            }
        }
    }

    // MARK: Shape state

    /// `force` also pulls down from the open notch; `sticky` stays until dismissed.
    func peek(_ kind: PeekKind, sticky: Bool = false, force: Bool = false, duration: Double = 2.8) {
        guard force ? !showingApproval : state != .expanded else { return }
        if (worldVisible || inNotchClocks || flash != nil) && !force { return }
        if kind == .track && nowTitle == nil { return }
        peekTask?.cancel()
        if force { pinned = false }
        peekKind = kind
        withAnimation(Anim.morph) { state = .peek }
        guard !sticky else { return }
        peekTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
            guard !Task.isCancelled, self.state == .peek else { return }
            withAnimation(Anim.morph) { self.state = .collapsed }
        }
    }

    // MARK: World clocks

    var worldVisible: Bool { state == .peek && peekKind == .world }
    /// True while a clock strip or time zone label is up, so fullscreen hiding doesn't swallow it.
    var zonePeekActive: Bool {
        if inNotchClocks || flash != nil { return true }
        return state == .peek && peekKind == .world
    }

    var worldTabVisible: Bool { state == .expanded && section == .tools && tool == .worldClock }

    func toggleWorld() {
        if settings.worldStyle == .inNotch && !settings.notchZones.isEmpty {
            worldTask?.cancel()
            if inNotchClocks { withAnimation(Anim.morph) { inNotchClocks = false }; return }
            guard !showingApproval else { return }
            if state != .collapsed { withAnimation(Anim.morph) { state = .collapsed } }
            pinned = false
            withAnimation(Anim.morph) { inNotchClocks = true }
            if settings.worldAutoHide {
                worldTask = Task {
                    try? await Task.sleep(nanoseconds: 8_000_000_000)
                    guard !Task.isCancelled else { return }
                    withAnimation(Anim.morph) { self.inNotchClocks = false }
                }
            }
            return
        }
        if settings.worldStyle == .open && settings.visibleSections.contains(.tools) && settings.visibleTools.contains(.worldClock) {
            if worldTabVisible { collapse(); return }
            expand(pinned: true)
            selectSection(.tools)
            selectTool(.worldClock)
            return
        }
        if worldVisible { withAnimation(Anim.morph) { state = .collapsed } }
        else { peek(.world, sticky: !settings.worldAutoHide, force: true, duration: 8) }
    }

    /// Everything else steps aside for a moment and the notch shows `f` at its normal size.
    func showFlash(_ f: Flash, seconds: Double = 2.2) {
        guard !showingApproval else { return }
        peekTask?.cancel()
        flashTask?.cancel()
        pinned = false
        if state != .collapsed { withAnimation(Anim.morph) { state = .collapsed } }
        withAnimation(Anim.morph) { flash = f }
        flashTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            withAnimation(Anim.morph) { self.flash = nil }
        }
    }

    /// Moves this Mac to the next saved time zone, and flashes the new one.
    func cycleMacZone() { switchMacZone(to: nil) }

    func switchMacZone(to target: ZoneEntry?) {
        let zones = settings.zones
        guard !zones.isEmpty else { showFlash(Flash(left: "No time zones", right: "Add in Settings", ok: false)); return }
        let next: ZoneEntry
        if let t = target { next = t } else {
            // Entries can share a time zone (two cities in Virginia), so skip to one that really changes it.
            let start = zones.firstIndex { $0.isMacZone } ?? -1
            next = (1...zones.count).map { zones[(start + $0) % zones.count] }.first { !$0.isMacZone } ?? zones[0]
        }
        guard ZoneSwitcher.shared.enabled else {
            showFlash(Flash(left: "Can't change yet", right: "Settings → Allow", ok: false), seconds: 2.8)
            return
        }
        ZoneSwitcher.shared.switchTo(next.tzID) { [weak self] ok in
            self?.showFlash(ok ? Flash(left: next.label, right: "\(next.time(Date())) \(next.abbreviation)")
                               : Flash(left: "Couldn't change", right: "Check Settings", ok: false))
        }
    }

    func expand(pinned p: Bool = false) {
        peekTask?.cancel()
        pinned = p
        guard state != .expanded else { return }
        if !settings.visibleSections.contains(section) { section = settings.visibleSections[0] }
        withAnimation(Anim.morph) { state = .expanded }
        if section == .music && tab == .library && home.isEmpty { loadHome() }
    }

    func expandForDrop() {
        expand()
        if settings.visibleSections.contains(.tray) { selectSection(.tray) }
    }

    func collapse() {
        guard !showingApproval else { return }
        pinned = false
        guard state != .collapsed else { return }
        withAnimation(Anim.morph) { state = .collapsed }
    }

    func toggle() {
        if state == .expanded { collapse() } else { expand(pinned: true) }
    }

    func selectSection(_ s: NotchSection) {
        withAnimation(Anim.tab) { section = s }
        if s == .calendar { calendar.refresh() }
        if s == .tools && tool == .shortcuts { shortcuts.loadIfNeeded() }
        if s == .music && tab == .library && home.isEmpty { loadHome() }
    }

    func select(_ t: MusicTab) {
        withAnimation(Anim.tab) {
            section = .music
            tab = t
        }
        if t == .search { focusSearchToken += 1 }
        if t == .library && home.isEmpty { loadHome() }
    }

    func selectTool(_ t: ToolKind) {
        withAnimation(Anim.tab) { tool = t }
        if t == .shortcuts { shortcuts.loadIfNeeded() }
    }

    var stashVisible: Bool { state == .expanded && section == .tools && tool == .clipboard && settings.clipboardHistory }

    /// The Stash hotkey: open on Stash with the search box ready, or close if it is already showing.
    func toggleStash() {
        if stashVisible { collapse(); return }
        clipboard.query = ""
        expand(pinned: true)
        selectSection(.tools)
        selectTool(.clipboard)
        clipboard.focusToken += 1
    }

    func handleStashKey(_ e: NSEvent) -> Bool { stashVisible && clipboard.handleKey(e) }

    func escape() {
        if showingApproval { return }
        if stashVisible && !clipboard.query.isEmpty { clipboard.query = ""; return }
        if section == .music && tab == .library && !homeRoute.isEmpty { back(); return }
        if section == .music && tab == .search && !searchRoute.isEmpty { back(); return }
        collapse()
    }

    private func trayAdded(_ n: Int) {
        if state == .expanded {
            if section != .tray && settings.visibleSections.contains(.tray) { selectSection(.tray) }
        } else if settings.isOn(.tray) {
            peek(.tray(n))
        }
    }

    private func agentChanged(_ p: [AgentRequest]) {
        objectWillChange.send()
        guard settings.isOn(.agents) else { return }
        if !p.isEmpty {
            agentPinned = true
            peekTask?.cancel()
            pinned = true
            if state != .expanded { withAnimation(Anim.morph) { state = .expanded } }
        } else if agentPinned {
            agentPinned = false
            pinned = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.collapse() }
        }
    }

    // MARK: Search

    private func queryChanged(_ q: String) {
        if suppressQueryChange { suppressQueryChange = false; return }
        if showingResults { withAnimation(Anim.quick) { showingResults = false } }
        if !searchRoute.isEmpty { searchRoute = [] }
        suggestTask?.cancel()
        let trimmed = q.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { suggestions = []; return }
        suggestTask = Task {
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard !Task.isCancelled else { return }
            let s = (try? await InnerTube.shared.suggestions(trimmed)) ?? []
            guard !Task.isCancelled else { return }
            self.suggestions = Array(s.prefix(6))
        }
    }

    func clearRecent() {
        withAnimation(Anim.quick) { recent = [] }
        UserDefaults.standard.removeObject(forKey: "recentSearches")
    }

    func submit(_ text: String? = nil) {
        let q = (text ?? query).trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        if q != query { suppressQueryChange = true; query = q }
        suggestTask?.cancel()
        recent.removeAll { $0.caseInsensitiveCompare(q) == .orderedSame }
        recent.insert(q, at: 0)
        recent = Array(recent.prefix(6))
        UserDefaults.standard.set(recent, forKey: "recentSearches")
        searchRoute = []
        withAnimation(Anim.tab) { showingResults = true }
        runSearch()
    }

    func setFilter(_ f: SearchFilter) {
        guard f != filter else { return }
        withAnimation(Anim.quick) { filter = f }
        runSearch()
    }

    private func runSearch() {
        let q = query
        let f = filter
        searchTask?.cancel()
        searching = true
        searchError = nil
        searchTask = Task {
            do {
                let r = try await InnerTube.shared.search(q, filter: f)
                guard !Task.isCancelled else { return }
                withAnimation(Anim.quick) { self.results = r }
            } catch {
                if Task.isCancelled { return }
                self.searchError = "Couldn't search. Check your connection."
            }
            self.searching = false
        }
    }

    // MARK: Music navigation

    func activate(_ item: MusicItem, context: [Track]? = nil) {
        switch item {
        case .song(let t): player.play(t, in: context)
        case .collection(let c): open(.collection(c))
        case .artist(let a): open(.artist(a))
        }
    }

    func open(_ r: Route) {
        withAnimation(Anim.tab) {
            section = .music
            if tab == .library {
                homeRoute.append(r)
            } else {
                tab = .search
                searchRoute.append(r)
            }
        }
    }

    func openLibrary(_ r: Route) {
        if !signedIn {
            withAnimation(Anim.morph) { showSignIn = true }
            return
        }
        open(r)
    }

    func back() {
        withAnimation(Anim.tab) {
            if tab == .library { _ = homeRoute.popLast() } else { _ = searchRoute.popLast() }
        }
    }

    func detail(for r: Route) -> DetailModel {
        if let d = detailCache[r] { return d }
        let d = DetailModel(route: r)
        detailCache[r] = d
        return d
    }

    func loadHome() {
        guard !homeLoading else { return }
        homeLoading = true
        homeError = nil
        Task {
            do {
                let h = try await InnerTube.shared.home()
                withAnimation(Anim.quick) { self.home = h }
            } catch {
                if case InnerTubeError.noResults = error { self.homeError = error.localizedDescription }
                else { self.homeError = "Couldn't load music home." }
            }
            self.homeLoading = false
        }
    }

    // MARK: Account and settings

    func refreshAuth() async {
        await InnerTube.shared.refreshCookies()
        signedIn = InnerTube.shared.isSignedIn
        if signedIn { showSignIn = false }
    }

    func skipSignIn() {
        UserDefaults.standard.set(true, forKey: "skippedSignIn")
        withAnimation(Anim.morph) { showSignIn = false }
    }

    func resetLibraryCaches() {
        home = []
        homeRoute = []
        detailCache.removeAll()
        if state == .expanded && section == .music && tab == .library { loadHome() }
    }

    func signOut() {
        Task {
            let store = WKWebsiteDataStore.default()
            let types = WKWebsiteDataStore.allWebsiteDataTypes()
            let records = await store.dataRecords(ofTypes: types)
            let mine = records.filter { $0.displayName.contains("youtube") || $0.displayName.contains("google") }
            await store.removeData(ofTypes: types, for: mine)
            await self.refreshAuth()
            self.resetLibraryCaches()
        }
    }

    var appVersion: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        return "\(v) (build \(b))"
    }

    var launchAtLogin: Bool { SMAppService.mainApp.status == .enabled }

    func toggleLaunchAtLogin() {
        do {
            if launchAtLogin { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
        } catch {
            NSLog("Drift: launch at login failed: \(error)")
        }
        objectWillChange.send()
    }
}

/// Loads one album, playlist, artist or library page. Cached per route, so going back is instant.
@MainActor
final class DetailModel: ObservableObject {
    let route: Route
    @Published var data: DetailData?
    @Published var error: String?
    private var loading = false

    init(route: Route) {
        self.route = route
        load()
    }

    func load() {
        guard !loading else { return }
        loading = true
        error = nil
        let r = route
        Task {
            do {
                switch r {
                case .collection(let c):
                    self.data = try await InnerTube.shared.collection(c.id)
                case .artist(let a):
                    self.data = try await InnerTube.shared.artist(a.id)
                case .library:
                    let l = try await InnerTube.shared.libraryPlaylists()
                    self.data = DetailData(title: "Your playlists", subtitle: "\(l.count) playlists", thumbnail: nil,
                                           isArtist: false, tracks: [], collections: l)
                }
            } catch {
                self.error = InnerTube.shared.isSignedIn ? "Couldn't load this page." : "Sign in to see this."
            }
            self.loading = false
        }
    }
}
