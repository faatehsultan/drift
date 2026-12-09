import SwiftUI

// Shared vocabulary for every earbuds driver. A driver turns a brand's wire protocol into these types,
// so the notch, the settings and the hotkeys never care which brand is connected.

/// The listening modes Drift can switch, in hotkey order (⌃⌥ 1, 2, 3, 4).
enum ListeningMode: String, CaseIterable, Identifiable, Hashable {
    case noiseCancelling, transparency, off, adaptive
    var id: String { rawValue }

    var title: String {
        switch self {
        case .noiseCancelling: return "Noise Cancelling"
        case .transparency: return "Transparency"
        case .off: return "Off"
        case .adaptive: return "Adaptive"
        }
    }

    var symbol: String {
        switch self {
        case .noiseCancelling: return "ear"
        case .transparency: return "person.wave.2"
        case .off: return "headphones"
        case .adaptive: return "sparkles"
        }
    }

    var accent: Color {
        switch self {
        case .noiseCancelling: return Color(red: 0.26, green: 0.52, blue: 0.98)
        case .transparency: return Color(red: 0.18, green: 0.70, blue: 0.50)
        case .off: return Color(red: 0.93, green: 0.56, blue: 0.20)
        case .adaptive: return Color(red: 0.62, green: 0.42, blue: 0.96)
        }
    }

    /// One line shown under the picker.
    var blurb: String {
        switch self {
        case .noiseCancelling: return "Blocks out the world around you."
        case .transparency: return "Lets outside sound in."
        case .off: return "No noise processing."
        case .adaptive: return "Blends noise control to your surroundings."
        }
    }
}

/// Everything a driver knows about the earbuds right now. Fields a brand can't report stay nil.
struct EarbudsSnapshot: Equatable {
    var mode: ListeningMode?
    var left: Int?
    var right: Int?
    var caseLevel: Int?
    var leftCharging = false
    var rightCharging = false
    var caseCharging = false
    var firmware: String?
    /// Soundcore only: the raw sound-mode bytes, for the extra options (NC type, strength, voice focus).
    var soundcore: SoundcoreModes?

    var hasBattery: Bool { left != nil || right != nil || caseLevel != nil }
    /// The lowest bud, which is the one that decides when you run out.
    var lowestBud: Int? { [left, right].compactMap { $0 }.min() }
}

enum EarbudsEvent {
    case ready
    case closed
    case failed(String)
    case update(EarbudsSnapshot)
}

enum EarbudsBrand: String, CaseIterable, Identifiable {
    case apple = "Apple"
    case soundcore = "Soundcore"
    var id: String { rawValue }
}

enum EarbudsDriverKind { case airPods, soundcoreD1202 }

/// A supported product. Adding a model that speaks an existing protocol is one line in `catalog`.
struct EarbudsProduct: Identifiable, Hashable {
    let id: String
    let brand: EarbudsBrand
    let name: String
    let symbol: String
    let driver: EarbudsDriverKind
    /// Which modes it can switch between. Empty means battery only.
    let modes: [ListeningMode]
    /// Lowercase words that identify a paired Bluetooth device as this brand's.
    let hints: [String]
    /// Not yet confirmed on real hardware.
    var beta = false

    var canSwitchModes: Bool { !modes.isEmpty }

    var summary: String {
        guard canSwitchModes else { return "Battery only" }
        return modes.map { $0.title }.joined(separator: " · ")
    }

    static let catalog: [EarbudsProduct] = {
        let pro: [ListeningMode] = [.noiseCancelling, .transparency, .off]
        let adaptive = pro + [.adaptive]
        func apple(_ id: String, _ name: String, _ symbol: String, _ modes: [ListeningMode]) -> EarbudsProduct {
            EarbudsProduct(id: id, brand: .apple, name: name, symbol: symbol, driver: .airPods,
                           modes: modes, hints: ["airpods"], beta: true)
        }
        return [
            apple("airpods-pro-3", "AirPods Pro 3", "airpodspro", adaptive),
            apple("airpods-pro-2", "AirPods Pro 2", "airpodspro", adaptive),
            apple("airpods-pro-1", "AirPods Pro", "airpodspro", pro),
            apple("airpods-max", "AirPods Max", "airpodsmax", pro),
            apple("airpods-4-anc", "AirPods 4 with Active Noise Cancellation", "airpods", adaptive),
            apple("airpods-4", "AirPods 4", "airpods", []),
            apple("airpods-3", "AirPods (3rd generation)", "airpods", []),
            apple("airpods-2", "AirPods (2nd generation)", "airpods", []),
            EarbudsProduct(id: "soundcore-r60i-nc", brand: .soundcore, name: "Soundcore R60i NC (also P31i)",
                           symbol: "headphones", driver: .soundcoreD1202, modes: pro,
                           hints: ["r60i", "p31i", "soundcore"], beta: true),
        ]
    }()

    static func find(_ id: String?) -> EarbudsProduct? { catalog.first { $0.id == id } }

    /// Catalog entries whose name or brand contains every word in `query`.
    static func search(_ query: String) -> [EarbudsProduct] {
        let words = query.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return catalog }
        return catalog.filter { p in
            let hay = (p.brand.rawValue + " " + p.name).lowercased()
            return words.allSatisfy { hay.contains($0) }
        }
    }
}

struct PairedDevice: Identifiable, Hashable {
    let name: String
    let address: String
    var id: String { address }
}

/// Which shortcut did the user press.
enum EarbudsHotkey: Hashable {
    case cycle
    case mode(ListeningMode)

    static let all: [EarbudsHotkey] = [.cycle] + ListeningMode.allCases.map { .mode($0) }

    var label: String {
        switch self {
        case .cycle: return "⌃⌥ N"
        case .mode(let m): return "⌃⌥ \((ListeningMode.allCases.firstIndex(of: m) ?? 0) + 1)"
        }
    }

    var title: String {
        switch self {
        case .cycle: return "Next mode"
        case .mode(let m): return m.title
        }
    }
}

extension ListeningMode {
    /// The mode after this one among `modes`, wrapping around. Starts at the first if this isn't in the list.
    func next(in modes: [ListeningMode]) -> ListeningMode? {
        guard !modes.isEmpty else { return nil }
        guard let i = modes.firstIndex(of: self) else { return modes[0] }
        return modes[(i + 1) % modes.count]
    }
}
