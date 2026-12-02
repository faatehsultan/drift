import XCTest
@testable import Drift

final class HTTPRequestParserTests: XCTestCase {
    private func raw(_ headers: String, body: String) -> Data {
        Data("POST /claude HTTP/1.1\r\n\(headers)\r\n\r\n\(body)".utf8)
    }

    func testWaitsForTheWholeBody() {
        let full = raw("Content-Length: 5", body: "hello")
        XCTAssertEqual(HTTPRequestParser.parse(full.prefix(full.count - 2)), .incomplete)
        guard case .request(let h, let body) = HTTPRequestParser.parse(full) else { return XCTFail("no request") }
        XCTAssertEqual(String(data: body, encoding: .utf8), "hello")
        XCTAssertEqual(h["content-length"], "5")
    }

    func testRejectsHugeBodies() {
        XCTAssertEqual(HTTPRequestParser.parse(raw("Content-Length: 99999999", body: "")), .tooLarge)
        XCTAssertEqual(HTTPRequestParser.parse(Data(count: HTTPRequestParser.maxBytes + 1)), .tooLarge)
    }
}

@MainActor
final class AgentAuthTests: XCTestCase {
    private let ok = ["x-drift-token": "t", "host": "127.0.0.1:47823"]

    func testAcceptsOurHook() { XCTAssertTrue(AgentModel.isAuthorized(ok, token: "t")) }

    func testRejectsBrowsersAndGuessers() {
        XCTAssertFalse(AgentModel.isAuthorized(ok.merging(["origin": "https://evil.com"]) { $1 }, token: "t"))
        XCTAssertFalse(AgentModel.isAuthorized(ok.merging(["x-drift-token": "nope"]) { $1 }, token: "t"))
        XCTAssertFalse(AgentModel.isAuthorized(ok.merging(["host": "evil.com:47823"]) { $1 }, token: "t"))
        XCTAssertFalse(AgentModel.isAuthorized([:], token: "t"))
    }
}

@MainActor
final class HookSettingsTests: XCTestCase {
    func testInstallKeepsOtherSettingsAndIsRepeatable() {
        let other: [String: Any] = ["matcher": "Bash", "hooks": [["type": "command", "command": "/x/mine.sh"]]]
        let start: [String: Any] = ["model": "opus", "hooks": ["PermissionRequest": [other], "Stop": [other]]]
        let twice = AgentModel.addingHook(to: AgentModel.addingHook(to: start))
        let hooks = twice["hooks"] as? [String: Any]
        XCTAssertEqual((hooks?["PermissionRequest"] as? [[String: Any]])?.count, 2)
        XCTAssertEqual(twice["model"] as? String, "opus")
        XCTAssertNotNil(hooks?["Stop"])
    }

    func testUninstallRestoresTheOriginal() {
        let start: [String: Any] = ["model": "opus"]
        let back = AgentModel.removingHook(from: AgentModel.addingHook(to: start))
        XCTAssertEqual(back as NSDictionary, start as NSDictionary)
    }
}

final class ParserTests: XCTestCase {
    func testSongFromTwoRowItem() {
        let item: JSON = [
            "title": ["runs": [["text": "Hello"]]],
            "subtitle": ["runs": [["text": "Song"], ["text": " • "], ["text": "Adele"]]],
            "navigationEndpoint": ["watchEndpoint": ["videoId": "abc123"]]
        ]
        guard case .song(let t)? = Parser.twoRow(item) else { return XCTFail("not a song") }
        XCTAssertEqual(t.videoId, "abc123")
        XCTAssertEqual(t.title, "Hello")
        XCTAssertEqual(t.artist, "Adele")
    }

    func testCreditsFindsDuration() {
        XCTAssertEqual(Parser.credits([["text": "Adele"], ["text": " • "], ["text": "3:45"]]).duration, "3:45")
    }

    func testUnknownResponseGivesNothing() {
        XCTAssertTrue(Parser.search(["unexpected": "shape"]).items.isEmpty)
    }
}

final class ClipItemTests: XCTestCase {
    func testOldSavedHistoryStillLoadsAsText() throws {
        let old = #"[{"id":"7F0E7A5C-3B1D-4B7E-9C47-0C2B1B8B6A11","text":"hello","date":0,"pinned":true}]"#
        let items = try JSONDecoder().decode([ClipItem].self, from: Data(old.utf8))
        XCTAssertEqual(items.first?.kind, .text)
        XCTAssertEqual(items.first?.text, "hello")
        XCTAssertEqual(items.first?.pinned, true)
    }

    func testSameContentPerKind() {
        XCTAssertTrue(ClipItem(text: "a").sameContent(as: ClipItem(text: "a")))
        XCTAssertFalse(ClipItem(text: "a").sameContent(as: ClipItem(text: "a", kind: .files, paths: ["/a"])))
        XCTAssertTrue(ClipItem(text: "x", kind: .image, digest: "d1").sameContent(as: ClipItem(text: "y", kind: .image, digest: "d1")))
        XCTAssertFalse(ClipItem(text: "x", kind: .files, paths: ["/a"]).sameContent(as: ClipItem(text: "x", kind: .files, paths: ["/b"])))
    }
}

final class WorldClockTests: XCTestCase {
    func testDefaultLabelIsTheCity() {
        XCTAssertEqual(ZoneEntry(tzID: "America/New_York").label, "New York")
    }

    func testOffsetBetweenZones() {
        let z = ZoneEntry(tzID: "Asia/Kolkata")
        let now = Date()
        let diff = z.tz.secondsFromGMT(for: now) - TimeZone.autoupdatingCurrent.secondsFromGMT(for: now)
        XCTAssertEqual(z.offset(now) == "Same time", diff == 0)
    }

    func testInstallScriptRejectsBadUsers() {
        XCTAssertTrue(ZoneSwitcher.validUser("faateh.s"))
        XCTAssertFalse(ZoneSwitcher.validUser("a b\nALL=(ALL) NOPASSWD: ALL"))
    }
}

final class ZoneSearchTests: XCTestCase {
    func testAbbreviationFindsPacific() {
        XCTAssertEqual(ZoneSearch.offline("pst").first?.tzID, "America/Los_Angeles")
    }

    func testStateByNameAndAbbreviation() {
        XCTAssertEqual(ZoneSearch.offline("va").first?.label, "Virginia")
        XCTAssertEqual(ZoneSearch.offline("virg").first?.tzID, "America/New_York")
    }

    func testOldSavedZonesStillLoad() throws {
        let old = #"[{"id":"Asia/Karachi","label":"Karachi"}]"#
        let z = try JSONDecoder().decode([ZoneEntry].self, from: Data(old.utf8))
        XCTAssertEqual(z.first?.tzID, "Asia/Karachi")
    }
}
