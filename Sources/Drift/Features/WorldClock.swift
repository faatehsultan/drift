import SwiftUI
import AppKit

/// One saved place or zone. `id` is unique per entry, so "Woodbridge, VA" and "Arlington, VA" can both
/// be saved even though they share a time zone. Older saves used the zone name as the id.
struct ZoneEntry: Codable, Identifiable, Equatable, Hashable {
    var id: String
    var tzID: String
    var label: String
    var detail: String

    enum CodingKeys: String, CodingKey { case id, tzID, label, detail }

    init(tzID: String, label: String? = nil, detail: String = "") {
        id = UUID().uuidString
        self.tzID = tzID
        self.label = label ?? Self.city(tzID)
        self.detail = detail
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        tzID = try c.decodeIfPresent(String.self, forKey: .tzID) ?? id
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? Self.city(tzID)
        detail = try c.decodeIfPresent(String.self, forKey: .detail) ?? ""
    }

    var tz: TimeZone { TimeZone(identifier: tzID) ?? .current }

    static func city(_ id: String) -> String {
        (id.split(separator: "/").last.map(String.init) ?? id).replacingOccurrences(of: "_", with: " ")
    }

    // MARK: Display

    func time(_ now: Date) -> String {
        let f = DateFormatter()
        f.timeZone = tz
        f.setLocalizedDateFormatFromTemplate("jm")
        return f.string(from: now)
    }

    /// "3:42" and "PM" apart, so the period can be set small. 24-hour clocks give an empty period.
    func timeParts(_ now: Date) -> (String, String) {
        let s = time(now)
        guard let r = s.rangeOfCharacter(from: .letters) else { return (s, "") }
        let main = s[..<r.lowerBound].trimmingCharacters(in: .whitespaces)
        let rest = s[r.lowerBound...].trimmingCharacters(in: .whitespaces)
        return main.isEmpty ? (rest, "") : (main, rest)
    }

    var abbreviation: String { tz.abbreviation() ?? "" }

    /// "+3h", "−5h 30m" or "Same time", relative to this Mac.
    func offset(_ now: Date) -> String {
        let diff = tz.secondsFromGMT(for: now) - TimeZone.autoupdatingCurrent.secondsFromGMT(for: now)
        if diff == 0 { return "Same time" }
        let m = abs(diff) / 60
        let body = m % 60 == 0 ? "\(m / 60)h" : "\(m / 60)h \(m % 60)m"
        return (diff > 0 ? "+" : "−") + body
    }

    /// "Today", "Tomorrow" or "Yesterday" there, compared with here.
    func day(_ now: Date) -> String {
        var there = Calendar(identifier: .gregorian)
        there.timeZone = tz
        var here = Calendar(identifier: .gregorian)
        here.timeZone = .autoupdatingCurrent
        let a = there.dateComponents([.year, .month, .day], from: now)
        let b = here.dateComponents([.year, .month, .day], from: now)
        let d = there.dateComponents([.day], from: here.date(from: b) ?? now, to: there.date(from: a) ?? now).day ?? 0
        return d > 0 ? "Tomorrow" : d < 0 ? "Yesterday" : "Today"
    }

    func isDaytime(_ now: Date) -> Bool {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = tz
        return (6..<18).contains(c.component(.hour, from: now))
    }

    var isMacZone: Bool { tzID == TimeZone.autoupdatingCurrent.identifier }
}

/// Changing the system time zone needs root. One admin prompt installs a tiny root-owned helper
/// plus a sudoers rule that allows only that helper, which only accepts a real zone name.
@MainActor
final class ZoneSwitcher: ObservableObject {
    static let shared = ZoneSwitcher()

    static let helperPath = "/usr/local/libexec/drift-set-timezone"
    static let sudoersPath = "/etc/sudoers.d/drift-timezone"

    @Published private(set) var busy = false
    @Published var status = ""

    var enabled: Bool {
        FileManager.default.fileExists(atPath: Self.helperPath) && FileManager.default.fileExists(atPath: Self.sudoersPath)
    }

    static func validUser(_ s: String) -> Bool { s.range(of: "^[A-Za-z0-9._-]+$", options: .regularExpression) != nil }

    static func installScript(user: String) -> String {
        """
        set -e
        mkdir -p /usr/local/libexec
        cat > \(helperPath) <<'EOF'
        #!/bin/sh
        # Installed by Drift. Sets the system time zone to one valid zone name.
        [ $# -eq 1 ] || exit 64
        case "$1" in *..*|/*|*[!A-Za-z0-9_+/-]*) exit 65;; esac
        [ -f "/usr/share/zoneinfo/$1" ] || exit 65
        exec /usr/sbin/systemsetup -settimezone "$1"
        EOF
        chown root:wheel \(helperPath)
        chmod 755 \(helperPath)
        tmp=$(mktemp)
        echo "\(user) ALL=(root) NOPASSWD: \(helperPath)" > "$tmp"
        /usr/sbin/visudo -cf "$tmp"
        install -m 440 -o root -g wheel "$tmp" \(sudoersPath)
        rm -f "$tmp"
        """
    }

    static let removeScript = "rm -f \(sudoersPath) \(helperPath)"

    func setUp(_ on: Bool) {
        let user = NSUserName()
        guard !on || Self.validUser(user) else { status = "Can't enable for this account name."; return }
        let body = on ? Self.installScript(user: user) : Self.removeScript
        let file = NSTemporaryDirectory() + "drift-tz-\(UUID().uuidString).sh"
        do { try body.write(toFile: file, atomically: true, encoding: .utf8) } catch { status = "Couldn't write the setup script."; return }
        busy = true
        Task {
            let ok = await Self.run("/usr/bin/osascript", ["-e", "do shell script \"/bin/sh '\(file)'\" with administrator privileges"])
            try? FileManager.default.removeItem(atPath: file)
            busy = false
            status = ok ? "" : "Setup was cancelled or failed."
            objectWillChange.send()
        }
    }

    /// Switches the Mac's time zone. Calls back on the main actor with success.
    func switchTo(_ id: String, done: @escaping (Bool) -> Void) {
        guard enabled, !busy else { done(false); return }
        busy = true
        Task {
            let ok = await Self.run("/usr/bin/sudo", ["-n", Self.helperPath, id])
            if ok { NSTimeZone.resetSystemTimeZone() }
            busy = false
            done(ok)
        }
    }

    private static func run(_ exe: String, _ args: [String]) async -> Bool {
        await withCheckedContinuation { cont in
            DispatchQueue.global().async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: exe)
                p.arguments = args
                p.standardOutput = FileHandle.nullDevice
                p.standardError = FileHandle.nullDevice
                do { try p.run(); p.waitUntilExit(); cont.resume(returning: p.terminationStatus == 0) }
                catch { cont.resume(returning: false) }
            }
        }
    }
}

// MARK: - Notch: the three-zone strip

struct WorldStrip: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        if settings.notchZones.isEmpty {
            HStack(spacing: 8) {
                Image(systemName: "globe").foregroundColor(.dim)
                Text(settings.zones.isEmpty ? "Add time zones in Drift Settings" : "Pick zones to show in Drift Settings").font(.system(size: 12)).foregroundColor(.dim)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
        } else {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                HStack(spacing: 0) {
                    ForEach(Array(settings.notchZones.enumerated()), id: \.element.id) { i, z in
                        if i > 0 { Rectangle().fill(Color.white.opacity(0.1)).frame(width: 1, height: 38) }
                        ZoneCell(zone: z, now: ctx.date).frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }
}

struct ZoneCell: View {
    let zone: ZoneEntry
    let now: Date

    var body: some View {
        VStack(spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: zone.isDaytime(now) ? "sun.max.fill" : "moon.stars.fill")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundColor(zone.isDaytime(now) ? .yellow : Color(red: 0.55, green: 0.6, blue: 1))
                Text(zone.label.uppercased())
                    .font(.system(size: 9.5, weight: .semibold)).tracking(0.7)
                    .foregroundColor(.white.opacity(0.62)).lineLimit(1)
            }
            Text(zone.time(now))
                .font(.system(size: 21, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundColor(.white).lineLimit(1).minimumScaleFactor(0.7)
            Text(zone.isMacZone ? "Your Mac · \(zone.abbreviation)" : "\(zone.day(now)) · \(zone.offset(now))")
                .font(.system(size: 9.5, weight: .medium))
                .foregroundColor(zone.isMacZone ? .green.opacity(0.9) : .dim).lineLimit(1)
        }
        .padding(.horizontal, 6)
    }
}

// MARK: - Notch: clocks on the sides of the collapsed notch (same height, like music)

struct WorldInNotch: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var settings: AppSettings

    var body: some View {
        let zones = settings.notchZones
        let cell = NotchModel.worldCell
        TimelineView(.everyMinute) { ctx in
            if model.hasNotch {
                let left = Array(zones.prefix((zones.count + 1) / 2))
                let right = Array(zones.dropFirst(left.count))
                let side = CGFloat(max(left.count, right.count)) * cell + 20
                HStack(spacing: 0) {
                    HStack(spacing: 0) { ForEach(left) { MiniZone(zone: $0, now: ctx.date).frame(width: cell) } }
                        .frame(width: side)
                    Spacer(minLength: 0).frame(width: model.notchSize.width)
                    HStack(spacing: 0) { ForEach(right) { MiniZone(zone: $0, now: ctx.date).frame(width: cell) } }
                        .frame(width: side)
                }
            } else {
                HStack(spacing: 0) { ForEach(zones) { MiniZone(zone: $0, now: ctx.date).frame(width: cell) } }
                    .frame(maxWidth: .infinity)
            }
        }
        .transition(.opacity)
    }
}

/// Two tiny lines that fit the notch's height: place on top, time below.
struct MiniZone: View {
    let zone: ZoneEntry
    let now: Date

    var body: some View {
        let t = zone.timeParts(now)
        VStack(spacing: 0) {
            HStack(spacing: 3) {
                Image(systemName: zone.isDaytime(now) ? "sun.max.fill" : "moon.stars.fill")
                    .font(.system(size: 6.5, weight: .bold))
                    .foregroundColor(zone.isDaytime(now) ? .yellow : Color(red: 0.55, green: 0.6, blue: 1))
                Text(zone.label.uppercased())
                    .font(.system(size: 8, weight: .semibold)).tracking(0.5)
                    .foregroundColor(.white.opacity(0.6)).lineLimit(1)
            }
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(t.0).font(.system(size: 14, weight: .semibold, design: .rounded).monospacedDigit()).foregroundColor(.white)
                if !t.1.isEmpty { Text(t.1).font(.system(size: 7.5, weight: .bold)).foregroundColor(.white.opacity(0.6)) }
            }
            .lineLimit(1).fixedSize()
        }
        .padding(.horizontal, 3)
    }
}

// MARK: - Notch: the full list (Tools → World clock)

struct WorldClockTool: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var switcher = ZoneSwitcher.shared
    let onSwitch: (ZoneEntry) -> Void

    var body: some View {
        if settings.zones.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "globe").font(.system(size: 22)).foregroundColor(.dim)
                Text("No time zones yet").font(.system(size: 13, weight: .semibold)).foregroundColor(.white)
                Text("Add them in Drift Settings → Time zones").font(.system(size: 11)).foregroundColor(.dim)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 6) {
                        ForEach(Array(settings.zones.enumerated()), id: \.element.id) { i, z in
                            row(z, index: i, now: ctx.date)
                        }
                    }
                    .padding(.horizontal, 16).padding(.bottom, 12)
                }
            }
        }
    }

    private func row(_ z: ZoneEntry, index: Int, now: Date) -> some View {
        HStack(spacing: 10) {
            Image(systemName: z.isDaytime(now) ? "sun.max.fill" : "moon.stars.fill")
                .font(.system(size: 13))
                .foregroundColor(z.isDaytime(now) ? .yellow : Color(red: 0.55, green: 0.6, blue: 1))
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(z.label).font(.system(size: 13, weight: .semibold)).foregroundColor(.white).lineLimit(1)
                    if settings.isInNotch(z) { Image(systemName: "rectangle.topthird.inset.filled").font(.system(size: 9)).foregroundColor(.dim) }
                }
                Text(z.isMacZone ? "Your Mac · \(z.abbreviation)" : "\(z.day(now)) · \(z.offset(now)) · \(z.abbreviation)")
                    .font(.system(size: 10.5)).foregroundColor(z.isMacZone ? .green.opacity(0.9) : .dim)
            }
            Spacer(minLength: 0)
            Text(z.time(now)).font(.system(size: 18, weight: .semibold, design: .rounded).monospacedDigit()).foregroundColor(.white)
            Button { onSwitch(z) } label: {
                Image(systemName: z.isMacZone ? "checkmark.circle.fill" : "desktopcomputer")
                    .font(.system(size: 13)).foregroundColor(z.isMacZone ? .green : .white.opacity(0.75))
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(Color.white.opacity(0.1)))
            }
            .buttonStyle(PressStyle())
            .help(z.isMacZone ? "This Mac is on this time zone" : "Use as this Mac's time zone")
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.07)))
    }
}
