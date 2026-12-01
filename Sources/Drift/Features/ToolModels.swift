import AppKit
import SwiftUI
import IOKit.ps
import CryptoKit

// MARK: - Notes

@MainActor
final class NotesModel: ObservableObject {
    @Published var text: String {
        didSet { UserDefaults.standard.set(text, forKey: "notes") }
    }
    init() { text = UserDefaults.standard.string(forKey: "notes") ?? "" }
}

// MARK: - To-dos

struct Todo: Identifiable, Codable, Hashable {
    var id = UUID()
    var title: String
    var done = false
    var created = Date()
}

@MainActor
final class TodoModel: ObservableObject {
    @Published private(set) var items: [Todo] = []

    init() {
        if let d = UserDefaults.standard.data(forKey: "todos"), let s = try? JSONDecoder().decode([Todo].self, from: d) {
            items = s
        }
    }

    var remaining: Int { items.filter { !$0.done }.count }
    var open: [Todo] { items.filter { !$0.done } }

    func add(_ title: String) {
        withAnimation(Anim.quick) { items.insert(Todo(title: title), at: 0) }
        save()
    }

    func toggle(_ t: Todo) {
        guard let i = items.firstIndex(where: { $0.id == t.id }) else { return }
        withAnimation(Anim.quick) {
            items[i].done.toggle()
            // Done items sink to the bottom.
            let item = items.remove(at: i)
            if item.done { items.append(item) } else { items.insert(item, at: 0) }
        }
        save()
    }

    func remove(_ t: Todo) {
        withAnimation(Anim.quick) { items.removeAll { $0.id == t.id } }
        save()
    }

    func clearDone() {
        withAnimation(Anim.quick) { items.removeAll { $0.done } }
        save()
    }

    private func save() {
        if let d = try? JSONEncoder().encode(items) { UserDefaults.standard.set(d, forKey: "todos") }
    }
}

// MARK: - Timer and Pomodoro

@MainActor
final class TimerModel: ObservableObject {
    enum Phase { case timer, focus, rest }

    @Published private(set) var phase: Phase = .timer
    @Published private(set) var duration: TimeInterval = 300
    @Published private(set) var remaining: TimeInterval = 300
    @Published private(set) var running = false
    @Published private(set) var active = false
    @Published private(set) var focusDone = 0
    @Published private(set) var pomodoro = false

    var onFinish: (String) -> Void = { _ in }
    private var endDate: Date?
    private var ticker: Timer?

    var progress: Double { duration > 0 ? 1 - remaining / duration : 0 }

    var label: String {
        if pomodoro { return phase == .focus ? "Focus" : "Break" }
        if running { return "Running" }
        return active ? "Paused" : "Ready"
    }

    func setMinutes(_ m: Double) {
        stopTicker()
        pomodoro = false
        phase = .timer
        duration = m * 60
        remaining = duration
        running = false
        active = false
    }

    func startPomodoro() {
        pomodoro = true
        phase = .focus
        focusDone = 0
        duration = 25 * 60
        remaining = duration
        start()
    }

    func start() {
        guard remaining > 0 else { return }
        endDate = Date().addingTimeInterval(remaining)
        running = true
        active = true
        startTicker()
    }

    func pause() {
        tick()
        running = false
        stopTicker()
    }

    func toggle() { if running { pause() } else { start() } }

    func reset() {
        stopTicker()
        running = false
        active = false
        if pomodoro { phase = .focus; duration = 25 * 60 }
        remaining = duration
    }

    func adjust(_ seconds: TimeInterval) {
        let r = max(10, remaining + seconds)
        if running { endDate = Date().addingTimeInterval(r) }
        remaining = r
        duration = max(r, duration + seconds)
    }

    private func startTicker() {
        stopTicker()
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }

    private func stopTicker() {
        ticker?.invalidate()
        ticker = nil
    }

    private func tick() {
        guard running, let end = endDate else { return }
        let r = max(0, end.timeIntervalSinceNow)
        if abs(r - remaining) >= 0.2 || r == 0 { remaining = r }
        if r <= 0 { finish() }
    }

    private func finish() {
        stopTicker()
        running = false
        NSSound(named: NSSound.Name("Glass"))?.play()
        if pomodoro {
            if phase == .focus {
                focusDone += 1
                phase = .rest
                duration = (focusDone % 4 == 0 ? 15 : 5) * 60
                onFinish("Focus done, take a break")
            } else {
                phase = .focus
                duration = 25 * 60
                onFinish("Break's over, back to it")
            }
            remaining = duration
            start()
        } else {
            active = false
            remaining = duration
            onFinish("Time's up")
        }
    }
}

// MARK: - Clipboard history

struct ClipItem: Identifiable, Codable, Hashable {
    enum Kind: String, Codable { case text, image, files }

    var id = UUID()
    var kind = Kind.text
    /// What the row shows and search matches: the copied text, "Image 800×600", or the file names.
    var text: String
    var date = Date()
    var pinned = false
    /// Files: where they live. Stash keeps the paths, never a copy of the files.
    var paths: [String] = []
    /// Images: hash of the PNG, to spot the same image copied twice.
    var digest: String?

    init(text: String, kind: Kind = .text, paths: [String] = [], digest: String? = nil) {
        self.text = text
        self.kind = kind
        self.paths = paths
        self.digest = digest
    }

    // Older saved history has only id, text, date, pinned.
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        text = try c.decode(String.self, forKey: .text)
        date = try c.decode(Date.self, forKey: .date)
        pinned = try c.decode(Bool.self, forKey: .pinned)
        kind = try c.decodeIfPresent(Kind.self, forKey: .kind) ?? .text
        paths = try c.decodeIfPresent([String].self, forKey: .paths) ?? []
        digest = try c.decodeIfPresent(String.self, forKey: .digest)
    }

    func sameContent(as o: ClipItem) -> Bool {
        guard kind == o.kind else { return false }
        switch kind {
        case .text: return text == o.text
        case .image: return digest == o.digest
        case .files: return paths == o.paths
        }
    }
}

/// Where Stash keeps copied images: a PNG plus a small thumbnail per item.
enum StashStore {
    static let dir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let d = base.appendingPathComponent("Drift/Stash", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        return d
    }()

    static func imageURL(_ id: UUID) -> URL { dir.appendingPathComponent("\(id).png") }
    static func thumbURL(_ id: UUID) -> URL { dir.appendingPathComponent("\(id)-t.png") }

    static func delete(_ id: UUID) {
        try? FileManager.default.removeItem(at: imageURL(id))
        try? FileManager.default.removeItem(at: thumbURL(id))
    }

    /// PNG bytes for whatever image is on the pasteboard, plus its pixel size.
    static func pngFromPasteboard(_ pb: NSPasteboard) -> (data: Data, w: Int, h: Int)? {
        var data = pb.data(forType: .png)
        if data == nil, let tiff = pb.data(forType: .tiff), let rep = NSBitmapImageRep(data: tiff) {
            data = rep.representation(using: .png, properties: [:])
        }
        guard let png = data, let rep = NSBitmapImageRep(data: png) else { return nil }
        return (png, rep.pixelsWide, rep.pixelsHigh)
    }

    /// Saves the image and a 96 px thumbnail. Returns false if the thumbnail couldn't be made.
    @discardableResult
    static func save(png: Data, id: UUID) -> Bool {
        guard (try? png.write(to: imageURL(id), options: .atomic)) != nil,
              let img = NSImage(data: png), img.size.width > 0, img.size.height > 0 else { return false }
        let scale = min(1, 96 / max(img.size.width, img.size.height))
        let size = NSSize(width: max(1, img.size.width * scale), height: max(1, img.size.height * scale))
        let thumb = NSImage(size: size)
        thumb.lockFocus()
        img.draw(in: NSRect(origin: .zero, size: size))
        thumb.unlockFocus()
        guard let tiff = thumb.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let out = rep.representation(using: .png, properties: [:]) else { return false }
        return (try? out.write(to: thumbURL(id), options: .atomic)) != nil
    }

    private static let thumbs = NSCache<NSUUID, NSImage>()

    static func thumb(_ id: UUID) -> NSImage? {
        if let t = thumbs.object(forKey: id as NSUUID) { return t }
        guard let t = NSImage(contentsOf: thumbURL(id)) else { return nil }
        thumbs.setObject(t, forKey: id as NSUUID)
        return t
    }
}

/// Stash: Drift's clipboard manager. History, instant search and keyboard-first picking.
@MainActor
final class ClipboardModel: ObservableObject {
    @Published private(set) var items: [ClipItem] = []
    @Published private(set) var copiedId: UUID?
    @Published private(set) var paused = false
    @Published private(set) var notice: String?
    @Published var query = "" { didSet { selectedId = nil } }
    @Published var selectedId: UUID?
    /// Bumped to move keyboard focus into the search box.
    @Published var focusToken = 0

    /// Set by the notch: closes it and returns keyboard focus to the app the user was in.
    var releaseFocus: () -> Void = {}
    var closeNotch: () -> Void = {}

    private var lastChange = NSPasteboard.general.changeCount
    private var timer: Timer?
    private var noticeTask: Task<Void, Never>?
    private static let secretTypes: [NSPasteboard.PasteboardType] = [
        "org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType",
        "com.agilebits.onepassword", "com.typeit4me.clipping", "de.petermaurer.TransientPasteboardType",
        "Pasteboard generator type", "net.antelle.keeweb"
    ].map { NSPasteboard.PasteboardType($0) }
    /// Copies made inside these apps are never saved.
    private static let ignoredApps: Set<String> = [
        "com.1password.1password", "com.agilebits.onepassword7", "com.agilebits.onepassword-osx",
        "com.bitwarden.desktop", "com.apple.keychainaccess", "com.apple.Passwords",
        "org.keepassxc.keepassxc", "com.lastpass.LastPass", "com.dashlane.Dashlane"
    ]

    init() {
        if let d = UserDefaults.standard.data(forKey: "clipboard"), let s = try? JSONDecoder().decode([ClipItem].self, from: d) {
            items = s
        }
        let t = Timer(timeInterval: 0.7, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    // MARK: What the list shows

    /// Pinned first, then newest; filtered by the search box.
    var shown: [ClipItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let all = q.isEmpty ? items : items.filter { $0.text.localizedCaseInsensitiveContains(q) }
        return all.filter { $0.pinned } + all.filter { !$0.pinned }
    }

    var selection: UUID? {
        let list = shown
        if let id = selectedId, list.contains(where: { $0.id == id }) { return id }
        return list.first?.id
    }

    func moveSelection(_ delta: Int) {
        let list = shown
        guard !list.isEmpty else { return }
        let cur = list.firstIndex { $0.id == selection } ?? 0
        selectedId = list[min(max(cur + delta, 0), list.count - 1)].id
    }

    // MARK: Recording

    private func poll() {
        let pb = NSPasteboard.general
        guard pb.changeCount != lastChange else { return }
        lastChange = pb.changeCount
        guard AppSettings.shared.clipboardHistory, !paused else { return }
        if let app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier, Self.ignoredApps.contains(app) { return }
        let types = pb.types ?? []
        if types.contains(where: { Self.secretTypes.contains($0) }) { return }
        guard var item = capture(pb) else { return }
        if let i = items.firstIndex(where: { $0.sameContent(as: item) }) {
            // Copied again: bring the old entry to the top and keep its pin.
            var old = items.remove(at: i)
            old.date = Date()
            items.insert(old, at: 0)
        } else {
            if item.kind == .image {
                guard let png = pendingPNG, StashStore.save(png: png, id: item.id) else { pendingPNG = nil; return }
                pendingPNG = nil
            }
            item.date = Date()
            items.insert(item, at: 0)
        }
        trim()
        save()
    }

    private var pendingPNG: Data?
    private static let maxImageBytes = 10_000_000

    /// Files first, then text, then a bare image (a screenshot, or "Copy Image" in Preview).
    private func capture(_ pb: NSPasteboard) -> ClipItem? {
        pendingPNG = nil
        let urls = (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        if !urls.isEmpty {
            let names = urls.map { $0.lastPathComponent }
            let label = names.count == 1 ? names[0] : "\(names[0]) + \(names.count - 1) more"
            return ClipItem(text: label, kind: .files, paths: urls.map { $0.path })
        }
        if let s = pb.string(forType: .string) {
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, s.count < 20000 else { return nil }
            return ClipItem(text: s)
        }
        guard let img = StashStore.pngFromPasteboard(pb), img.data.count <= Self.maxImageBytes else { return nil }
        pendingPNG = img.data
        let digest = SHA256.hash(data: img.data).map { String(format: "%02x", $0) }.joined()
        return ClipItem(text: "Image \(img.w)×\(img.h)", kind: .image, digest: digest)
    }

    func togglePaused() {
        paused.toggle()
        say(paused ? "Paused. Nothing you copy is saved." : "Recording again.")
    }

    // MARK: Using an item

    func copy(_ item: ClipItem) {
        let pb = NSPasteboard.general
        switch item.kind {
        case .text:
            pb.clearContents()
            pb.setString(item.text, forType: .string)
        case .image:
            guard let png = try? Data(contentsOf: StashStore.imageURL(item.id)) else {
                say("That image is no longer saved."); return
            }
            pb.clearContents()
            pb.setData(png, forType: .png)
            if let tiff = NSImage(data: png)?.tiffRepresentation { pb.setData(tiff, forType: .tiff) }
        case .files:
            let urls = item.paths.filter { FileManager.default.fileExists(atPath: $0) }.map { URL(fileURLWithPath: $0) }
            guard !urls.isEmpty else { say("Those files are gone."); return }
            pb.clearContents()
            pb.writeObjects(urls as [NSURL])
            if urls.count < item.paths.count { say("Some files are gone; copied the rest.") }
        }
        lastChange = pb.changeCount
        if let i = items.firstIndex(where: { $0.id == item.id }) {
            let it = items.remove(at: i)
            items.insert(it, at: 0)
        }
        withAnimation(Anim.quick) { copiedId = item.id }
        let id = item.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            if self?.copiedId == id { withAnimation(Anim.quick) { self?.copiedId = nil } }
        }
        save()
    }

    /// Copy, close the notch and press ⌘V in the app the user was in.
    func paste(_ item: ClipItem) {
        copy(item)
        guard AppSettings.shared.stashAutoPaste else { return }
        guard AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary) else {
            say("Copied. Allow Drift in Privacy & Security → Accessibility to paste automatically.", seconds: 5)
            return
        }
        closeNotch()
        releaseFocus()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { Self.pressCommandV() }
    }

    private static func pressCommandV() {
        let src = CGEventSource(stateID: .combinedSessionState)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: src, virtualKey: 9, keyDown: down)
            e?.flags = .maskCommand
            e?.post(tap: .cghidEventTap)
        }
    }

    func togglePin(_ item: ClipItem) {
        guard let i = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[i].pinned.toggle()
        save()
    }

    func remove(_ item: ClipItem) {
        items.removeAll { $0.id == item.id }
        discard([item])
        save()
    }

    func clear() {
        discard(items.filter { !$0.pinned })
        withAnimation(Anim.quick) { items.removeAll { !$0.pinned } }
        save()
    }

    // MARK: Keyboard

    private static let digitKeys: [UInt16: Int] = [18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9]

    /// Keys for the Stash view. Returns true when the key was used.
    func handleKey(_ e: NSEvent) -> Bool {
        let f = e.modifierFlags.intersection([.command, .option, .shift, .control])
        let list = shown
        func item(_ n: Int) -> ClipItem? { list.indices.contains(n - 1) ? list[n - 1] : nil }
        switch e.keyCode {
        case 125 where f.isEmpty: moveSelection(1); return true
        case 126 where f.isEmpty: moveSelection(-1); return true
        case 36, 76:
            guard let id = selection, let it = list.first(where: { $0.id == id }) else { return true }
            if f == .option { paste(it) } else if f.isEmpty { copy(it) } else { return false }
            return true
        case 51 where f == .option:
            if let id = selection, let it = list.first(where: { $0.id == id }) { moveSelection(1); remove(it) }
            return true
        case 51 where f == [.option, .command]: clear(); return true
        case 35 where f == .option:
            if let id = selection, let it = list.first(where: { $0.id == id }) { togglePin(it) }
            return true
        default:
            if let n = Self.digitKeys[e.keyCode], let it = item(n) {
                if f == .command { copy(it); return true }
                if f == .option { paste(it); return true }
            }
            return false
        }
    }

    // MARK: Helpers

    private func say(_ text: String, seconds: Double = 2.5) {
        noticeTask?.cancel()
        withAnimation(Anim.quick) { notice = text }
        noticeTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            withAnimation(Anim.quick) { self.notice = nil }
        }
    }

    private func trim() {
        var unpinned = 0
        var dropped: [ClipItem] = []
        items = items.filter { item in
            if item.pinned { return true }
            unpinned += 1
            if unpinned > 50 { dropped.append(item) }
            return unpinned <= 50
        }
        discard(dropped)
    }

    /// Deletes the saved image files of items leaving the history.
    private func discard(_ gone: [ClipItem]) {
        for i in gone where i.kind == .image { StashStore.delete(i.id) }
    }

    private func save() {
        if let d = try? JSONEncoder().encode(items) { UserDefaults.standard.set(d, forKey: "clipboard") }
    }
}

// MARK: - Shortcuts

@MainActor
final class ShortcutsModel: ObservableObject {
    @Published private(set) var names: [String] = []
    @Published private(set) var loading = false
    @Published private(set) var running: String?
    private var loaded = false

    func loadIfNeeded() { if !loaded { load() } }

    func load() {
        loaded = true
        loading = true
        Task {
            let out = await Self.shell(["list"])
            self.names = out.split(separator: "\n").map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            self.loading = false
        }
    }

    func run(_ name: String) {
        running = name
        Task {
            _ = await Self.shell(["run", name])
            self.running = nil
        }
    }

    nonisolated static func shell(_ args: [String]) async -> String {
        await withCheckedContinuation { (c: CheckedContinuation<String, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
                p.arguments = args
                let pipe = Pipe()
                p.standardOutput = pipe
                p.standardError = Pipe()
                do {
                    try p.run()
                    let data = pipe.fileHandleForReading.readDataToEndOfFile()
                    p.waitUntilExit()
                    c.resume(returning: String(data: data, encoding: .utf8) ?? "")
                } catch {
                    c.resume(returning: "")
                }
            }
        }
    }
}

// MARK: - Battery

@MainActor
final class BatteryModel: ObservableObject {
    @Published private(set) var level = 100
    @Published private(set) var pluggedIn = false
    @Published private(set) var charging = false
    @Published private(set) var hasBattery = false

    var onPluggedIn: (Int) -> Void = { _ in }
    private var timer: Timer?
    private var first = true

    init() {
        refresh()
        let t = Timer(timeInterval: 5, repeats: true) { [weak self] _ in self?.refresh() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func refresh() {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else {
            hasBattery = false
            return
        }
        for ps in list {
            guard let desc = IOPSGetPowerSourceDescription(blob, ps)?.takeUnretainedValue() as? [String: Any],
                  (desc[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType else { continue }
            let cur = desc[kIOPSCurrentCapacityKey] as? Int ?? 0
            let max = desc[kIOPSMaxCapacityKey] as? Int ?? 100
            let plugged = (desc[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
            hasBattery = true
            level = max > 0 ? Int((Double(cur) / Double(max) * 100).rounded()) : cur
            charging = desc[kIOPSIsChargingKey] as? Bool ?? false
            if plugged && !pluggedIn && !first { onPluggedIn(level) }
            pluggedIn = plugged
            first = false
            return
        }
        hasBattery = false
    }
}
