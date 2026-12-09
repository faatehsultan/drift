import Foundation

// Apple Accessory Protocol (AAP): what AirPods speak over L2CAP PSM 0x1001. Reverse-engineered by the
// LibrePods project (github.com/kavishdevar/librepods). Packets are whole L2CAP SDUs, no extra framing.
// Not yet confirmed on real hardware from macOS: see docs/earbuds.md.

enum AirPodsProtocol {
    static let psm: UInt16 = 0x1001

    static let handshake: [UInt8] = [0x00, 0x00, 0x04, 0x00, 0x01, 0x00, 0x02, 0x00,
                                     0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]
    /// Asks the pods to push battery, noise control and ear detection changes to us.
    static let subscribe: [UInt8] = [0x04, 0x00, 0x04, 0x00, 0x0F, 0x00, 0xFF, 0xFF, 0xFF, 0xFF]

    private static let prefix: [UInt8] = [0x04, 0x00, 0x04, 0x00]
    private static let batteryHeader: [UInt8] = prefix + [0x04, 0x00]
    private static let noiseHeader: [UInt8] = prefix + [0x09, 0x00, 0x0D]

    /// Noise control byte: 1 off, 2 noise cancelling, 3 transparency, 4 adaptive.
    static func wireValue(_ m: ListeningMode) -> UInt8 {
        switch m {
        case .off: return 1
        case .noiseCancelling: return 2
        case .transparency: return 3
        case .adaptive: return 4
        }
    }

    static func mode(wire v: UInt8) -> ListeningMode? {
        ListeningMode.allCases.first { wireValue($0) == v }
    }

    static func setMode(_ m: ListeningMode) -> [UInt8] { noiseHeader + [wireValue(m), 0x00, 0x00, 0x00] }

    /// Folds one inbound packet into `snapshot`. Returns false when it isn't one we understand.
    @discardableResult
    static func apply(_ p: [UInt8], to snapshot: inout EarbudsSnapshot) -> Bool {
        if p.count >= 8, Array(p[0..<noiseHeader.count]) == noiseHeader {
            guard let m = mode(wire: p[noiseHeader.count]) else { return false }
            snapshot.mode = m
            return true
        }
        // Battery: header, count, then count x [component, 0x01, level, status, 0x01].
        if p.count >= 7, Array(p[0..<batteryHeader.count]) == batteryHeader {
            let count = Int(p[6])
            for i in 0..<count {
                let at = 7 + i * 5
                guard at + 4 < p.count else { break }
                let level = Int(p[at + 2])
                guard level <= 100 else { continue }
                let status = p[at + 3]
                if status == 0x04 { continue } // disconnected: keep the last level, don't report 0
                let charging = status == 0x01
                switch p[at] {
                case 0x04: snapshot.left = level; snapshot.leftCharging = charging
                case 0x02: snapshot.right = level; snapshot.rightCharging = charging
                case 0x08: snapshot.caseLevel = level; snapshot.caseCharging = charging
                case 0x01: snapshot.left = level; snapshot.leftCharging = charging // one unit (AirPods Max)
                default: break
                }
            }
            return true
        }
        return false
    }
}
