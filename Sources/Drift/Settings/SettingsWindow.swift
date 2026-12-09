import AppKit
import SwiftUI

@MainActor
final class SettingsWindowController {
    private var window: NSWindow?
    private let model: NotchModel

    init(model: NotchModel) { self.model = model }

    func show() {
        if window == nil {
            let view = SettingsView(model: model, settings: model.settings, agent: model.agent, calendar: model.calendar)
            let w = NSWindow(contentViewController: NSHostingController(rootView: view))
            w.title = "Drift Settings"
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.setContentSize(NSSize(width: 580, height: 620))
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

struct SettingsView: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var settings: AppSettings
    @ObservedObject var agent: AgentModel
    @ObservedObject var calendar: CalendarModel

    var body: some View {
        TabView {
            general.tabItem { Label("General", systemImage: "gearshape") }
            layout.tabItem { Label("Layout", systemImage: "rectangle.3.group") }
            timeZones.tabItem { Label("Time zones", systemImage: "globe") }
            EarbudsSettings(earbuds: model.earbuds, settings: settings).tabItem { Label("Earbuds", systemImage: "airpodspro") }
            home.tabItem { Label("Home", systemImage: "square.grid.2x2") }
            activities.tabItem { Label("Live activities", systemImage: "bolt.horizontal") }
            integrations.tabItem { Label("Integrations", systemImage: "puzzlepiece") }
        }
        .frame(width: 580, height: 620)
    }

    private var general: some View {
        Form {
            Section("Appearance") {
                Picker("Theme", selection: Binding(get: { settings.theme }, set: { settings.theme = $0 })) {
                    ForEach(Theme.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Text("Glass uses Liquid Glass on macOS 26 and later, and a frosted blur before that.")
                    .font(.caption).foregroundColor(.secondary)
            }
            Section("Behavior") {
                Slider(value: Binding(get: { settings.hoverDelay }, set: { settings.hoverDelay = $0 }), in: 0...0.6) {
                    Text("Hover delay")
                }
                Slider(value: Binding(get: { settings.collapseDelay }, set: { settings.collapseDelay = $0 }), in: 0.2...2) {
                    Text("Collapse delay")
                }
                Toggle("Hide in fullscreen apps", isOn: Binding(get: { model.hideInFullscreen }, set: { model.hideInFullscreen = $0 }))
                Toggle("Launch at login", isOn: Binding(get: { model.launchAtLogin }, set: { _ in model.toggleLaunchAtLogin() }))
                Toggle("Stash: keep clipboard history", isOn: Binding(get: { settings.clipboardHistory }, set: { settings.clipboardHistory = $0 }))
                Toggle("Stash: paste straight into the app (⌥↩)", isOn: Binding(get: { settings.stashAutoPaste }, set: { settings.stashAutoPaste = $0 }))
            }
            Section("Media") {
                Toggle("Control music and video playing in other apps", isOn: Binding(get: { settings.externalMedia }, set: { settings.externalMedia = $0 }))
                Toggle("Only one thing plays at a time", isOn: Binding(get: { settings.exclusiveAudio }, set: { settings.exclusiveAudio = $0 }))
                Text("Chrome, Safari, Arc, Spotify, Music and more show up in the notch with play, pause, skip and seek. Drift's own player always takes priority.")
                    .font(.caption).foregroundColor(.secondary)
            }
            Section("About") {
                LabeledContent("Version", value: model.appVersion)
                Button("Check for Updates…") { model.checkForUpdates() }
            }
            Section("Hotkeys") {
                LabeledContent("Show or hide", value: "⌥ Space")
                LabeledContent("Stash (clipboard)", value: "⌃⌘ V")
                LabeledContent("Search music", value: "⌥⌘ F")
                LabeledContent("Play or pause", value: "⌥⌘ P")
                LabeledContent("Previous, next", value: "⌥⌘ ← →")
                LabeledContent("Volume", value: "⌥⌘ ↑ ↓")
                LabeledContent("Like", value: "⌥⌘ L")
                LabeledContent("World clocks", value: "⌃⌥ T")
                LabeledContent("Next Mac time zone", value: "⌃⌥ Z")
            }
        }
        .formStyle(.grouped)
    }

    private var layout: some View {
        Form {
            Section("Sections in the notch · drag to reorder") {
                List {
                    ForEach(settings.sectionOrder) { s in
                        HStack {
                            Image(systemName: "line.3.horizontal").foregroundColor(.secondary)
                            Toggle(isOn: settings.shownBinding(\.hiddenSections, s)) { Label(s.title, systemImage: s.icon) }
                        }
                    }
                    .onMove { settings.sectionOrder.move(fromOffsets: $0, toOffset: $1) }
                }
                .frame(height: 180)
            }
            Section("Music tabs") {
                ForEach(MusicTab.allCases.filter { $0.optional }) { t in
                    Toggle(isOn: settings.shownBinding(\.hiddenMusicTabs, t)) { Label(t.title, systemImage: t.icon) }
                }
            }
            Section("Tools · drag to reorder") {
                List {
                    ForEach(settings.toolOrder) { t in
                        HStack {
                            Image(systemName: "line.3.horizontal").foregroundColor(.secondary)
                            Toggle(isOn: settings.shownBinding(\.hiddenTools, t)) { Label(t.title, systemImage: t.icon) }
                        }
                    }
                    .onMove { settings.toolOrder.move(fromOffsets: $0, toOffset: $1) }
                }
                .frame(height: 210)
            }
        }
        .formStyle(.grouped)
    }

    private var timeZones: some View { TimeZonesSettings(settings: settings) }

    private var home: some View {
        Form {
            Section("Home widgets · drag to reorder") {
                List {
                    ForEach(settings.widgetOrder) { w in
                        HStack {
                            Image(systemName: "line.3.horizontal").foregroundColor(.secondary)
                            Toggle(isOn: settings.shownBinding(\.hiddenWidgets, w)) { Label(w.title, systemImage: w.icon) }
                        }
                    }
                    .onMove { settings.widgetOrder.move(fromOffsets: $0, toOffset: $1) }
                }
                .frame(height: 250)
                Text("Four widgets fit without scrolling.").font(.caption).foregroundColor(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var activities: some View {
        Form {
            Section("Show in the notch") {
                ForEach(ActivityKind.allCases) { a in
                    Toggle(a.title, isOn: settings.shownBinding(\.disabledActivities, a))
                }
            }
            Section("Meetings") {
                Stepper("Alert \(settings.meetingLead) min before a meeting",
                        value: Binding(get: { settings.meetingLead }, set: { settings.meetingLead = $0 }), in: 1...30)
            }
        }
        .formStyle(.grouped)
    }

    private var integrations: some View {
        Form {
            Section("YouTube Music") {
                HStack {
                    Text(model.signedIn ? "Signed in" : "Not signed in")
                    Spacer()
                    Button(model.signedIn ? "Sign out" : "Sign in") {
                        if model.signedIn { model.signOut() } else { model.openSignInWindow() }
                    }
                }
            }
            Section("Calendar") {
                HStack {
                    Text(calendarStatus)
                    Spacer()
                    if calendar.access == .unknown { Button("Allow access") { calendar.requestAccess() } }
                    if calendar.access == .denied { Button("Open Privacy settings") { calendar.openPrivacySettings() } }
                }
            }
            Section("Claude Code") {
                Text("Approve or deny Claude Code permission requests right from the notch. Installs a small hook in ~/.claude/settings.json (a backup is saved next to it).")
                    .font(.caption).foregroundColor(.secondary)
                HStack {
                    Text(agent.hookInstalled ? "Hook installed" : "Not installed")
                    Spacer()
                    Button(agent.hookInstalled ? "Remove hook" : "Install hook") {
                        if agent.hookInstalled { agent.uninstallHook() } else { agent.installHook() }
                    }
                }
                if !agent.status.isEmpty { Text(agent.status).font(.caption).foregroundColor(.secondary) }
            }
        }
        .formStyle(.grouped)
    }

    private var calendarStatus: String {
        switch calendar.access {
        case .granted: return "Connected"
        case .denied: return "Access denied"
        case .unknown: return "Not connected"
        }
    }
}

struct TimeZonesSettings: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var switcher = ZoneSwitcher.shared
    @ObservedObject private var search = ZoneSearch.shared

    private static let popular = ["America/Los_Angeles", "America/New_York", "America/Chicago", "America/Sao_Paulo",
                                  "Europe/London", "Europe/Berlin", "Asia/Dubai", "Asia/Karachi",
                                  "Asia/Kolkata", "Asia/Singapore", "Asia/Tokyo", "Australia/Sydney"]

    var body: some View {
        Form {
            Section {
                if settings.zones.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "globe.europe.africa.fill").font(.system(size: 26)).foregroundColor(.accentColor)
                        Text("No time zones yet").font(.headline)
                        Text("Search for a city, state or zone like PST below, or tap a popular place.")
                            .font(.caption).foregroundColor(.secondary).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 12)
                } else {
                    List {
                        ForEach(settings.zones) { z in row(z) }
                            .onMove { settings.zones.move(fromOffsets: $0, toOffset: $1) }
                    }
                    .frame(height: min(max(CGFloat(settings.zones.count) * 34 + 8, 60), 210))
                }
            } header: {
                Text(settings.zones.isEmpty ? "Your time zones" : "Your time zones · \(settings.notchZones.count) of 3 shown in the notch")
            }

            Section("Add a city, state or time zone") {
                NativeSettingsField(text: search.query, placeholder: "Search: Woodbridge VA, Virginia, PST, Karachi…", search: true,
                                    onChange: { search.query = $0 },
                                    onSubmit: { if let c = search.results.first { add(c) } })
                    .frame(height: 24)

                if search.query.isEmpty {
                    Text("Popular").font(.caption).foregroundColor(.secondary)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8)], alignment: .leading, spacing: 8) {
                        ForEach(Self.popular.filter { id in !settings.zones.contains { $0.tzID == id } }, id: \.self) { id in
                            Button { add(ZoneCandidate(tzID: id, label: ZoneEntry.city(id), detail: "")) } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "plus").font(.system(size: 9, weight: .bold))
                                    Text(ZoneEntry.city(id)).lineLimit(1)
                                }
                                .font(.system(size: 12))
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .frame(maxWidth: .infinity)
                                .background(Capsule().fill(Color.primary.opacity(0.1)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } else {
                    dropdown
                }
            }

            Section("Pressing ⌃⌥ T") {
                Picker("Shows", selection: Binding(get: { settings.worldStyle }, set: { settings.worldStyle = $0 })) {
                    ForEach(WorldStyle.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Text(styleHelp).font(.caption).foregroundColor(.secondary)
                if settings.worldStyle != .open {
                    Toggle("Hide on its own after 8 seconds", isOn: Binding(get: { settings.worldAutoHide }, set: { settings.worldAutoHide = $0 }))
                }
            }

            Section("Change this Mac's time zone from a hotkey (⌃⌥ Z)") {
                HStack {
                    Label(switcher.enabled ? "Allowed" : "Not allowed yet",
                          systemImage: switcher.enabled ? "checkmark.circle.fill" : "lock.fill")
                        .foregroundColor(switcher.enabled ? .green : .primary)
                    Spacer()
                    Button(switcher.enabled ? "Turn off" : "Allow…") { switcher.setUp(!switcher.enabled) }
                        .disabled(switcher.busy)
                }
                Text("Changing the time zone needs administrator rights. Allowing it asks for your password once and installs a small helper that can only set the time zone. Also turn off “Set time zone automatically” in System Settings → General → Date & Time, or macOS will switch it back.")
                    .font(.caption).foregroundColor(.secondary)
                if !switcher.status.isEmpty { Text(switcher.status).font(.caption).foregroundColor(.orange) }
            }
        }
        .formStyle(.grouped)
    }

    private var styleHelp: String {
        switch settings.worldStyle {
        case .inNotch: return "The notch keeps its height and widens, like when music plays, with your zones on either side. Stays until you press the hotkey again."
        case .compact: return "Drops a slim strip with your zones below the notch. Press again to hide."
        case .open: return "Opens the notch on World clock with every zone listed. Press again to close."
        }
    }

    // MARK: Pieces

    private func row(_ z: ZoneEntry) -> some View {
        let on = settings.isInNotch(z)
        let full = !on && settings.notchZones.count >= 3
        return HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal").foregroundColor(.secondary)
            NativeSettingsField(text: z.label, placeholder: "Name", onChange: { new in
                if let i = settings.zones.firstIndex(where: { $0.id == z.id }) { settings.zones[i].label = new }
            })
            .frame(width: 130, height: 20)
            Text(z.detail.isEmpty ? z.tzID : "\(z.detail) · \(z.abbreviation)")
                .font(.caption).foregroundColor(.secondary).lineLimit(1)
            Spacer(minLength: 4)
            Button { settings.toggleNotch(z) } label: {
                Label(on ? "In notch" : "Show", systemImage: on ? "checkmark.circle.fill" : "circle")
                    .font(.caption).foregroundColor(on ? .accentColor : .secondary)
            }
            .buttonStyle(.borderless)
            .disabled(full)
            .help(full ? "The notch shows up to 3. Turn one off first." : "Show this zone in the notch")
            Button { settings.zones.removeAll { $0.id == z.id } } label: { Image(systemName: "minus.circle.fill") }
                .buttonStyle(.borderless).foregroundColor(.secondary)
        }
    }

    private var dropdown: some View {
        VStack(spacing: 0) {
            if search.results.isEmpty {
                Text(search.searching ? "Searching…" : "No match. Try a city (Woodbridge VA), a state, or a zone like PST.")
                    .font(.caption).foregroundColor(.secondary).padding(10)
            } else {
                ForEach(Array(search.results.enumerated()), id: \.element.id) { i, c in
                    if i > 0 { Divider() }
                    Button { add(c) } label: {
                        let z = c.entry
                        HStack(spacing: 10) {
                            Image(systemName: "mappin.circle.fill").foregroundColor(.accentColor)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(c.label)
                                if !c.detail.isEmpty { Text(c.detail).font(.caption).foregroundColor(.secondary).lineLimit(1) }
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 1) {
                                Text(z.time(Date())).font(.system(size: 13, weight: .medium).monospacedDigit())
                                Text("\(z.abbreviation) · \(z.offset(Date()))").font(.caption2).foregroundColor(.secondary)
                            }
                            Image(systemName: "plus.circle.fill").foregroundColor(.accentColor)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if search.searching {
                    Text("Looking for more places…").font(.caption2).foregroundColor(.secondary).padding(.vertical, 6)
                } else {
                    Text("Press Return to add the first result").font(.caption2).foregroundColor(.secondary).padding(.vertical, 6)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.12)))
    }

    private func add(_ c: ZoneCandidate) {
        withAnimation { settings.zones.append(c.entry) }
        // New zones fill the notch until it's full, so the first adds just show up.
        if settings.notchIDs != nil, settings.notchZones.count < 3, let z = settings.zones.last { settings.toggleNotch(z) }
        search.query = ""
    }
}
