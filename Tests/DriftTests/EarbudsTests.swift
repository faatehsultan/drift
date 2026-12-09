import XCTest
@testable import Drift

final class SoundcoreProtocolTests: XCTestCase {
    /// Real D1202 state body from OpenSCQ30's device faker (ambient=NC, byte1=0x50, NC type=multi-scene).
    static let stateBody: [UInt8] = [0x01, 0x01, 0x09, 0x09, 0x00, 0x00, 0x30, 0x31, 0x2E, 0x38, 0x33, 0x30, 0x31, 0x2E, 0x38, 0x33, 0x31, 0x32, 0x30, 0x32, 0x33, 0x34, 0x30, 0x39, 0x43, 0x39, 0x42, 0x34, 0x30, 0x33, 0x43, 0x45, 0x30, 0x31, 0x2E, 0x38, 0x33, 0x03, 0x00, 0x00, 0x78, 0x78, 0x78, 0x78, 0x78, 0x78, 0x78, 0x78, 0x78, 0x78, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x00, 0x00, 0x78, 0x78, 0x78, 0x78, 0x78, 0x78, 0x78, 0x78, 0x78, 0x78, 0x78, 0x78, 0x78, 0x78, 0x78, 0x78, 0x78, 0x78, 0x78, 0x78, 0x00, 0x00, 0x00, 0x00, 0x02, 0x78, 0x78, 0x78, 0x78, 0x78, 0x78, 0x78, 0x78, 0x78, 0x78, 0x78, 0x78, 0x78, 0x78, 0x78, 0x78, 0x78, 0x78, 0x78, 0x78, 0x00, 0x00, 0x0A, 0xFF, 0xFF, 0x63, 0x66, 0xFF, 0xFF, 0x44, 0x44, 0x33, 0x00, 0x50, 0x00, 0x02, 0x00, 0x00, 0x00, 0x00, 0x32, 0x01, 0x01, 0x00, 0x01, 0x01, 0x02, 0x00, 0x5A, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF]

    /// The same body wrapped as an inbound packet.
    static var stateFrame: [UInt8] {
        var f = SoundcoreProtocol.inboundHeader + [0x01, 0x01]
        let total = f.count + 2 + stateBody.count + 1
        f += [UInt8(total & 0xFF), UInt8(total >> 8)] + stateBody
        f.append(f.reduce(0) { $0 &+ $1 })
        return f
    }

    func testRequestStateMatchesOpenSCQ30Vector() {
        XCTAssertEqual(SoundcorePacket.requestState.encoded(), [0x08, 0xEE, 0x00, 0x00, 0x00, 0x01, 0x01, 0x0A, 0x00, 0x02])
    }

    func testSetFramingAndPreservedBytes() {
        var m = SoundcoreModes(bytes: Array(Self.stateBody[119..<127]))!
        m.mode = .off
        let p = m.setPacket().encoded()
        XCTAssertEqual(Array(p[5..<7]), [0x06, 0x81])
        XCTAssertEqual(Int(p[7]) | Int(p[8]) << 8, p.count)
        XCTAssertEqual(p[9], 2)       // off = ambient 2
        XCTAssertEqual(p[10], 0x50)   // strengths untouched
        XCTAssertEqual(p.last, p.dropLast().reduce(0, &+))
    }

    func testStateParsing() {
        let s = SoundcoreState(body: Self.stateBody)!
        XCTAssertEqual(s.modes.mode, .noiseCancelling)
        XCTAssertEqual(s.modes.bytes, [0, 0x50, 0, 2, 0, 0, 0, 0])
        XCTAssertEqual(s.left, 100)
        XCTAssertEqual(s.caseLevel, 40)
        XCTAssertEqual(s.firmware, "01.83")
        XCTAssertNil(SoundcoreState(body: Array(Self.stateBody.prefix(100))))
    }

    func testStreamParserHandlesFragmentationAndNoise() {
        var parser = SoundcoreStreamParser()
        let frame = Self.stateFrame
        XCTAssertTrue(parser.feed([0xAA, 0xBB] + Array(frame[0..<40])).isEmpty)
        let out = parser.feed(Array(frame[40...]) + frame)
        XCTAssertEqual(out.count, 2)
        XCTAssertEqual(out[0].body, Self.stateBody)
    }

    func testStreamParserDropsBadChecksum() {
        var parser = SoundcoreStreamParser()
        var bad = Self.stateFrame
        bad[bad.count - 1] &+= 1
        XCTAssertTrue(parser.feed(bad + Self.stateFrame).count == 1)
    }

    func testModeEditsPreserveOtherBits() {
        var m = SoundcoreModes(bytes: [0, 0x50, 0, 2, 0, 0, 0, 0])!
        m.manualStrength = 3
        m.ncType = .manual
        XCTAssertEqual(m.bytes[1], 0x30)
        m.bytes[1] = 0x52
        m.manualStrength = 1
        XCTAssertEqual(m.bytes[1], 0x12)
        m.manualStrength = 99
        XCTAssertEqual(m.manualStrength, 5)
        m.mode = .adaptive // Soundcore has none: ignored
        XCTAssertEqual(m.bytes[0], 0)
    }

    func testDetailLine() {
        XCTAssertEqual(SoundcoreModes(bytes: [0, 0x30, 0, 0, 0, 0, 0, 0])!.detail, "Manual · 3/5")
        XCTAssertEqual(SoundcoreModes(bytes: [1, 0x30, 1, 2, 0, 0, 0, 0])!.detail, "Voice focus")
        XCTAssertNil(SoundcoreModes(bytes: [2, 0x30, 0, 2, 0, 0, 0, 0])!.detail)
    }

    func testVendorUUID() {
        let faker: [UInt8] = [0x0C, 0xF1, 0x2D, 0x31, 0xFA, 0xC3, 0x45, 0x53, 0xBD, 0x80, 0xD6, 0x83, 0x2E, 0x7D, 0x12, 0x02]
        XCTAssertTrue(SoundcoreProtocol.isVendorRFCOMMUUID(faker))
        var spp = faker; spp[0] = 0
        XCTAssertFalse(SoundcoreProtocol.isVendorRFCOMMUUID(spp))
    }
}

final class AirPodsProtocolTests: XCTestCase {
    func testSetModePacket() {
        XCTAssertEqual(AirPodsProtocol.setMode(.noiseCancelling), [0x04, 0x00, 0x04, 0x00, 0x09, 0x00, 0x0D, 0x02, 0x00, 0x00, 0x00])
        XCTAssertEqual(AirPodsProtocol.setMode(.adaptive)[7], 4)
    }

    func testNoiseControlNotification() {
        var s = EarbudsSnapshot()
        XCTAssertTrue(AirPodsProtocol.apply([0x04, 0x00, 0x04, 0x00, 0x09, 0x00, 0x0D, 0x03, 0x00, 0x00, 0x00], to: &s))
        XCTAssertEqual(s.mode, .transparency)
        XCTAssertFalse(AirPodsProtocol.apply([0x04, 0x00, 0x04, 0x00, 0x09, 0x00, 0x0D, 0x09, 0x00, 0x00, 0x00], to: &s))
    }

    func testBatteryNotification() {
        // right 80% charging, left 90%, case 50%, all following the 5-byte entry layout
        let p: [UInt8] = [0x04, 0x00, 0x04, 0x00, 0x04, 0x00, 0x03,
                          0x02, 0x01, 80, 0x01, 0x01,
                          0x04, 0x01, 90, 0x02, 0x01,
                          0x08, 0x01, 50, 0x02, 0x01]
        var s = EarbudsSnapshot()
        XCTAssertTrue(AirPodsProtocol.apply(p, to: &s))
        XCTAssertEqual(s.right, 80); XCTAssertTrue(s.rightCharging)
        XCTAssertEqual(s.left, 90); XCTAssertFalse(s.leftCharging)
        XCTAssertEqual(s.caseLevel, 50)
    }

    func testDisconnectedBudKeepsLastLevelAndTruncationIsSafe() {
        var s = EarbudsSnapshot(left: 70)
        AirPodsProtocol.apply([0x04, 0x00, 0x04, 0x00, 0x04, 0x00, 0x01, 0x04, 0x01, 0, 0x04, 0x01], to: &s)
        XCTAssertEqual(s.left, 70)
        XCTAssertTrue(AirPodsProtocol.apply([0x04, 0x00, 0x04, 0x00, 0x04, 0x00, 0x05, 0x04, 0x01], to: &s)) // cut short: no crash
    }

    func testIgnoresUnknownPackets() {
        var s = EarbudsSnapshot()
        XCTAssertFalse(AirPodsProtocol.apply([0x01, 0x02], to: &s))
        XCTAssertFalse(AirPodsProtocol.apply([], to: &s))
    }
}

final class EarbudsCatalogTests: XCTestCase {
    func testCycleWrapsAndStartsAtFirstWhenUnknown() {
        let modes: [ListeningMode] = [.noiseCancelling, .transparency, .off]
        XCTAssertEqual(ListeningMode.off.next(in: modes), .noiseCancelling)
        XCTAssertEqual(ListeningMode.noiseCancelling.next(in: modes), .transparency)
        XCTAssertEqual(ListeningMode.adaptive.next(in: modes), .noiseCancelling)
        XCTAssertNil(ListeningMode.off.next(in: []))
    }

    func testSearchMatchesBrandAndName() {
        XCTAssertTrue(EarbudsProduct.search("airpods pro").allSatisfy { $0.brand == .apple })
        XCTAssertEqual(EarbudsProduct.search("soundcore").count, 1)
        XCTAssertTrue(EarbudsProduct.search("sony").isEmpty)
        XCTAssertEqual(EarbudsProduct.search("  ").count, EarbudsProduct.catalog.count)
    }

    func testCatalogIDsAreUnique() {
        let ids = EarbudsProduct.catalog.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
    }
}

@MainActor
final class EarbudsRequestTests: XCTestCase {
    func testRequestURLIsPrefilledAndEncoded() {
        let m = EarbudsModel(settings: AppSettings())
        XCTAssertNil(m.requestURL)
        m.requestText = "Sony WF-1000XM5 & friends"
        let url = m.requestURL!
        XCTAssertEqual(url.host, "github.com")
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
        XCTAssertEqual(items.first { $0.name == "title" }?.value, "Earbuds request: Sony WF-1000XM5 & friends")
        XCTAssertTrue(items.first { $0.name == "body" }!.value!.contains("Sony WF-1000XM5"))
    }
}
