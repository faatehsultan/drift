import SwiftUI
import AppKit
import MapKit

/// Something the user can add: a place ("Woodbridge, VA"), a state, or a plain zone ("Pacific Time").
struct ZoneCandidate: Identifiable, Hashable {
    let tzID: String
    let label: String
    let detail: String
    var id: String { tzID + "|" + label + "|" + detail }
    var entry: ZoneEntry { ZoneEntry(tzID: tzID, label: label, detail: detail) }
}

/// Type-to-search for zones. Instant offline matches (PST, Virginia, Karachi) first, then real
/// places from Apple Maps (Woodbridge VA) a moment later.
@MainActor
final class ZoneSearch: ObservableObject {
    static let shared = ZoneSearch()

    @Published var query = "" { didSet { if query != oldValue { run() } } }
    @Published private(set) var results: [ZoneCandidate] = []
    @Published private(set) var searching = false
    private var task: Task<Void, Never>?

    private func run() {
        task?.cancel()
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { results = []; searching = false; return }
        let local = Self.offline(q)
        results = local
        guard q.count >= 2 else { searching = false; return }
        searching = true
        task = Task {
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            let online = await Self.online(q)
            guard !Task.isCancelled else { return }
            var seen = Set(local.map { $0.id })
            results = Array((local + online.filter { seen.insert($0.id).inserted }).prefix(8))
            searching = false
        }
    }

    // MARK: Offline

    private struct Named { let keys: [String]; let tzID: String; let label: String }

    private static let named: [Named] = [
        Named(keys: ["PST", "PDT", "PT"], tzID: "America/Los_Angeles", label: "Pacific Time"),
        Named(keys: ["MST", "MDT", "MT"], tzID: "America/Denver", label: "Mountain Time"),
        Named(keys: ["CST", "CDT", "CT"], tzID: "America/Chicago", label: "Central Time"),
        Named(keys: ["EST", "EDT", "ET"], tzID: "America/New_York", label: "Eastern Time"),
        Named(keys: ["AKST", "AKDT"], tzID: "America/Anchorage", label: "Alaska Time"),
        Named(keys: ["HST", "HAST"], tzID: "Pacific/Honolulu", label: "Hawaii Time"),
        Named(keys: ["AST", "ADT"], tzID: "America/Halifax", label: "Atlantic Time"),
        Named(keys: ["NST", "NDT"], tzID: "America/St_Johns", label: "Newfoundland Time"),
        Named(keys: ["UTC", "GMT", "Z"], tzID: "UTC", label: "UTC"),
        Named(keys: ["BST"], tzID: "Europe/London", label: "British Time"),
        Named(keys: ["CET", "CEST"], tzID: "Europe/Paris", label: "Central European Time"),
        Named(keys: ["EET", "EEST"], tzID: "Europe/Athens", label: "Eastern European Time"),
        Named(keys: ["WET", "WEST"], tzID: "Europe/Lisbon", label: "Western European Time"),
        Named(keys: ["MSK"], tzID: "Europe/Moscow", label: "Moscow Time"),
        Named(keys: ["IST"], tzID: "Asia/Kolkata", label: "India Time"),
        Named(keys: ["PKT"], tzID: "Asia/Karachi", label: "Pakistan Time"),
        Named(keys: ["GST"], tzID: "Asia/Dubai", label: "Gulf Time"),
        Named(keys: ["IRST"], tzID: "Asia/Tehran", label: "Iran Time"),
        Named(keys: ["ICT"], tzID: "Asia/Bangkok", label: "Indochina Time"),
        Named(keys: ["WIB"], tzID: "Asia/Jakarta", label: "Western Indonesia Time"),
        Named(keys: ["SGT"], tzID: "Asia/Singapore", label: "Singapore Time"),
        Named(keys: ["HKT"], tzID: "Asia/Hong_Kong", label: "Hong Kong Time"),
        Named(keys: ["PHT", "PHST"], tzID: "Asia/Manila", label: "Philippine Time"),
        Named(keys: ["JST"], tzID: "Asia/Tokyo", label: "Japan Time"),
        Named(keys: ["KST"], tzID: "Asia/Seoul", label: "Korea Time"),
        Named(keys: ["AWST"], tzID: "Australia/Perth", label: "Western Australia Time"),
        Named(keys: ["ACST", "ACDT"], tzID: "Australia/Adelaide", label: "Central Australia Time"),
        Named(keys: ["AEST", "AEDT"], tzID: "Australia/Sydney", label: "Eastern Australia Time"),
        Named(keys: ["NZST", "NZDT"], tzID: "Pacific/Auckland", label: "New Zealand Time"),
        Named(keys: ["SAST"], tzID: "Africa/Johannesburg", label: "South Africa Time"),
        Named(keys: ["WAT"], tzID: "Africa/Lagos", label: "West Africa Time"),
        Named(keys: ["CAT"], tzID: "Africa/Maputo", label: "Central Africa Time"),
        Named(keys: ["EAT"], tzID: "Africa/Nairobi", label: "East Africa Time"),
        Named(keys: ["BRT"], tzID: "America/Sao_Paulo", label: "Brasília Time"),
        Named(keys: ["ART"], tzID: "America/Argentina/Buenos_Aires", label: "Argentina Time"),
    ]

    /// name|abbreviation|zone of the state's main population
    private static let states: [(name: String, abbr: String, tzID: String)] = """
    Alabama|AL|America/Chicago;Alaska|AK|America/Anchorage;Arizona|AZ|America/Phoenix;Arkansas|AR|America/Chicago;\
    California|CA|America/Los_Angeles;Colorado|CO|America/Denver;Connecticut|CT|America/New_York;Delaware|DE|America/New_York;\
    District of Columbia|DC|America/New_York;Florida|FL|America/New_York;Georgia|GA|America/New_York;Hawaii|HI|Pacific/Honolulu;\
    Idaho|ID|America/Boise;Illinois|IL|America/Chicago;Indiana|IN|America/Indiana/Indianapolis;Iowa|IA|America/Chicago;\
    Kansas|KS|America/Chicago;Kentucky|KY|America/Kentucky/Louisville;Louisiana|LA|America/Chicago;Maine|ME|America/New_York;\
    Maryland|MD|America/New_York;Massachusetts|MA|America/New_York;Michigan|MI|America/Detroit;Minnesota|MN|America/Chicago;\
    Mississippi|MS|America/Chicago;Missouri|MO|America/Chicago;Montana|MT|America/Denver;Nebraska|NE|America/Chicago;\
    Nevada|NV|America/Los_Angeles;New Hampshire|NH|America/New_York;New Jersey|NJ|America/New_York;New Mexico|NM|America/Denver;\
    New York|NY|America/New_York;North Carolina|NC|America/New_York;North Dakota|ND|America/Chicago;Ohio|OH|America/New_York;\
    Oklahoma|OK|America/Chicago;Oregon|OR|America/Los_Angeles;Pennsylvania|PA|America/New_York;Rhode Island|RI|America/New_York;\
    South Carolina|SC|America/New_York;South Dakota|SD|America/Chicago;Tennessee|TN|America/Chicago;Texas|TX|America/Chicago;\
    Utah|UT|America/Denver;Vermont|VT|America/New_York;Virginia|VA|America/New_York;Washington|WA|America/Los_Angeles;\
    West Virginia|WV|America/New_York;Wisconsin|WI|America/Chicago;Wyoming|WY|America/Denver
    """.split(separator: ";").map { row in
        let p = row.split(separator: "|").map(String.init)
        return (p[0], p[1], p[2])
    }

    static func offline(_ raw: String) -> [ZoneCandidate] {
        let q = raw.lowercased()
        let up = raw.uppercased()
        var out: [ZoneCandidate] = []

        for n in named where n.keys.contains(up) || (q.count >= 3 && n.label.lowercased().contains(q)) {
            out.append(ZoneCandidate(tzID: n.tzID, label: n.label, detail: n.keys.prefix(2).joined(separator: " / ")))
        }
        for s in states where q == s.abbr.lowercased() || (q.count >= 2 && s.name.lowercased().hasPrefix(q)) {
            out.append(ZoneCandidate(tzID: s.tzID, label: s.name, detail: "\(s.name), United States"))
        }
        let underscored = q.replacingOccurrences(of: " ", with: "_")
        let ids = TimeZone.knownTimeZoneIdentifiers.filter { id in
            id.lowercased().contains(underscored)
                || (q.count >= 3 && (TimeZone(identifier: id)?.localizedName(for: .standard, locale: .current)?.lowercased().contains(q) ?? false))
        }
        .sorted { ZoneEntry.city($0).lowercased().hasPrefix(q) && !ZoneEntry.city($1).lowercased().hasPrefix(q) }
        for id in ids.prefix(6) {
            let name = TimeZone(identifier: id)?.localizedName(for: .standard, locale: .current)
            out.append(ZoneCandidate(tzID: id, label: ZoneEntry.city(id), detail: name ?? id))
        }
        var seen = Set<String>()
        return Array(out.filter { seen.insert($0.id).inserted }.prefix(8))
    }

    // MARK: Apple Maps

    nonisolated static func online(_ q: String) async -> [ZoneCandidate] {
        let r = MKLocalSearch.Request()
        r.naturalLanguageQuery = q
        r.resultTypes = .address
        guard let resp = try? await MKLocalSearch(request: r).start() else { return [] }
        return resp.mapItems.compactMap { item in
            guard let tz = item.timeZone ?? item.placemark.timeZone else { return nil }
            let p = item.placemark
            let detail = [p.administrativeArea, p.country].compactMap { $0 }.joined(separator: ", ")
            return ZoneCandidate(tzID: tz.identifier, label: p.locality ?? item.name ?? q, detail: detail)
        }
    }
}

/// A real AppKit text field. SwiftUI's TextField would not take typing in the settings window.
struct NativeSettingsField: NSViewRepresentable {
    let text: String
    let placeholder: String
    var search = false
    let onChange: (String) -> Void
    var onSubmit: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let f: NSTextField = search ? NSSearchField() : NSTextField()
        f.placeholderString = placeholder
        if !search { f.isBordered = false; f.drawsBackground = false; f.focusRingType = .none }
        f.font = .systemFont(ofSize: 13)
        f.usesSingleLineMode = true
        f.lineBreakMode = .byTruncatingTail
        f.cell?.isScrollable = true
        f.stringValue = text
        f.delegate = context.coordinator
        return f
    }

    func updateNSView(_ f: NSTextField, context: Context) {
        context.coordinator.parent = self
        if f.stringValue != text && (f.currentEditor() == nil || text.isEmpty) { f.stringValue = text }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: NativeSettingsField
        init(_ p: NativeSettingsField) { parent = p }

        func controlTextDidChange(_ n: Notification) {
            if let f = n.object as? NSTextField { parent.onChange(f.stringValue) }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
            guard sel == #selector(NSResponder.insertNewline(_:)) else { return false }
            parent.onSubmit()
            return true
        }
    }
}
