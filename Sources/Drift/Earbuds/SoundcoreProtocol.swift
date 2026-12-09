import Foundation

// Soundcore D1202 (R60i NC / P31i) wire protocol, as reverse-engineered by OpenSCQ30
// (github.com/Oppzippy/OpenSCQ30). Pure Foundation so it can be unit tested without Bluetooth.
// Frame: header(5) | cmd(2) | length u16 LE (whole packet incl. checksum) | body | checksum (sum of prior bytes).

enum SoundcoreProtocol {
    static let outboundHeader: [UInt8] = [0x08, 0xEE, 0x00, 0x00, 0x00]
    static let inboundHeader: [UInt8] = [0x09, 0xFF, 0x00, 0x00, 0x01]

    static let cmdRequestState: [UInt8] = [0x01, 0x01]     // out: ask for the full state
    static let cmdStateUpdate: [UInt8] = [0x01, 0x01]      // in: full state
    static let cmdSetSoundModes: [UInt8] = [0x06, 0x81]    // out: set the 8 sound-mode bytes
    static let cmdSoundModesUpdate: [UInt8] = [0x06, 0x01] // in: the buds changed mode (a tap, say)

    /// Vendor RFCOMM service UUID 0cf12d31-fac3-4553-bd80-d6832e7xxxxx. The low 20 bits vary per model.
    /// `uuid` is the 16 raw bytes, big-endian.
    static func isVendorRFCOMMUUID(_ uuid: [UInt8]) -> Bool {
        let base: [UInt8] = [0x0C, 0xF1, 0x2D, 0x31, 0xFA, 0xC3, 0x45, 0x53,
                             0xBD, 0x80, 0xD6, 0x83, 0x2E, 0x70, 0x00, 0x00]
        guard uuid.count == 16 else { return false }
        return Array(uuid[0..<13]) == Array(base[0..<13]) && (uuid[13] & 0xF0) == 0x70
    }
}

struct SoundcorePacket: Equatable {
    var command: [UInt8]
    var body: [UInt8] = []

    func encoded() -> [UInt8] {
        var out = SoundcoreProtocol.outboundHeader + command
        let total = out.count + 2 + body.count + 1
        out += [UInt8(total & 0xFF), UInt8((total >> 8) & 0xFF)]
        out += body
        out.append(out.reduce(0) { $0 &+ $1 })
        return out
    }

    static let requestState = SoundcorePacket(command: SoundcoreProtocol.cmdRequestState)
}

/// Reassembles inbound packets from an RFCOMM byte stream. Data can arrive fragmented or coalesced.
struct SoundcoreStreamParser {
    private var buffer: [UInt8] = []

    mutating func feed(_ bytes: [UInt8]) -> [SoundcorePacket] {
        buffer += bytes
        var packets: [SoundcorePacket] = []
        let header = SoundcoreProtocol.inboundHeader
        while true {
            guard let start = Self.indexOfHeader(in: buffer, header: header) else {
                if buffer.count > header.count { buffer = Array(buffer.suffix(header.count - 1)) } // keep a partial header
                return packets
            }
            if start > 0 { buffer.removeFirst(start) }
            guard buffer.count >= 10 else { return packets }
            let length = Int(buffer[7]) | (Int(buffer[8]) << 8)
            guard length >= 10 else { buffer.removeFirst(1); continue }
            guard buffer.count >= length else { return packets }
            let frame = Array(buffer[0..<length])
            let expected = frame[0..<(length - 1)].reduce(0) { $0 &+ $1 }
            if frame[length - 1] == expected {
                packets.append(SoundcorePacket(command: [frame[5], frame[6]], body: Array(frame[9..<(length - 1)])))
                buffer.removeFirst(length)
            } else {
                buffer.removeFirst(1) // bad checksum: resync
            }
        }
    }

    private static func indexOfHeader(in buf: [UInt8], header: [UInt8]) -> Int? {
        guard buf.count >= header.count else { return nil }
        for i in 0...(buf.count - header.count) where Array(buf[i..<(i + header.count)]) == header { return i }
        return nil
    }
}

/// How noise cancelling is driven while the mode is `.noiseCancelling`.
enum SoundcoreNCType: UInt8, CaseIterable, Identifiable {
    case manual = 0, adaptive = 1, multiScene = 2
    var id: UInt8 { rawValue }
    var title: String {
        switch self {
        case .manual: return "Manual"
        case .adaptive: return "Adaptive"
        case .multiScene: return "Scenes"
        }
    }
}

enum SoundcoreTransparency: UInt8, CaseIterable, Identifiable {
    case full = 0, vocal = 1
    var id: UInt8 { rawValue }
    var title: String { self == .full ? "Full" : "Voice focus" }
}

/// The 8 sound-mode bytes, kept raw so fields we don't model are written back untouched.
/// [0] ambient (0 NC, 1 transparency, 2 normal)   [1] manual NC strength 1-5 << 4 | adaptive strength
/// [2] transparency kind   [3] NC type   [4] wind noise   [5] unknown   [6] multi-scene   [7] real-time adaptive
struct SoundcoreModes: Equatable {
    static let size = 8
    var bytes: [UInt8]

    init?(bytes: [UInt8]) {
        guard bytes.count == Self.size else { return nil }
        self.bytes = bytes
    }

    var mode: ListeningMode? {
        get {
            switch bytes[0] {
            case 0: return .noiseCancelling
            case 1: return .transparency
            case 2: return .off
            default: return nil
            }
        }
        set {
            switch newValue {
            case .noiseCancelling?: bytes[0] = 0
            case .transparency?: bytes[0] = 1
            case .off?: bytes[0] = 2
            default: break // Soundcore has no adaptive top-level mode
            }
        }
    }

    var transparency: SoundcoreTransparency? {
        get { SoundcoreTransparency(rawValue: bytes[2]) }
        set { if let v = newValue { bytes[2] = v.rawValue } }
    }

    var ncType: SoundcoreNCType? {
        get { SoundcoreNCType(rawValue: bytes[3]) }
        set { if let v = newValue { bytes[3] = v.rawValue } }
    }

    /// Manual NC strength 1...5 (high nibble of byte 1; the low nibble is the adaptive strength, preserved).
    var manualStrength: Int {
        get { min(max(Int(bytes[1] >> 4), 1), 5) }
        set { bytes[1] = (UInt8(min(max(newValue, 1), 5)) << 4) | (bytes[1] & 0x0F) }
    }

    /// OpenSCQ30 always writes 0 for the unknown byte, so we do too.
    func setPacket() -> SoundcorePacket {
        var b = bytes
        b[5] = 0
        return SoundcorePacket(command: SoundcoreProtocol.cmdSetSoundModes, body: b)
    }

    /// Short secondary line for the flash and the picker.
    var detail: String? {
        switch mode {
        case .noiseCancelling?:
            switch ncType {
            case .manual?: return "Manual · \(manualStrength)/5"
            case .adaptive?: return "Adaptive"
            case .multiScene?: return "Scenes"
            case nil: return nil
            }
        case .transparency?: return transparency == .vocal ? "Voice focus" : "Full"
        default: return nil
        }
    }
}

/// The buds' full state packet (cmd 01 01), decoded.
struct SoundcoreState: Equatable {
    var left: Int
    var right: Int
    var leftCharging: Bool
    var rightCharging: Bool
    var caseLevel: Int
    var modes: SoundcoreModes
    var firmware: String

    // Offsets in the D1202 state body, from OpenSCQ30's annotated device faker.
    static let minBodyLength = 127
    static let modesOffset = 119

    /// Battery raw 0...9 means (raw+1)*10 %.
    static func percent(_ raw: UInt8) -> Int { min(Int(raw) + 1, 10) * 10 }

    init?(body b: [UInt8]) {
        guard b.count >= Self.minBodyLength,
              let m = SoundcoreModes(bytes: Array(b[Self.modesOffset..<(Self.modesOffset + SoundcoreModes.size)]))
        else { return nil }
        left = Self.percent(b[2])
        right = Self.percent(b[3])
        leftCharging = b[4] != 0
        rightCharging = b[5] != 0
        caseLevel = Self.percent(b[37])
        modes = m
        firmware = String(bytes: b[6..<11], encoding: .ascii) ?? "?" // left bud, e.g. "01.83"
    }

    var snapshot: EarbudsSnapshot {
        EarbudsSnapshot(mode: modes.mode, left: left, right: right, caseLevel: caseLevel,
                        leftCharging: leftCharging, rightCharging: rightCharging,
                        firmware: firmware, soundcore: modes)
    }
}
