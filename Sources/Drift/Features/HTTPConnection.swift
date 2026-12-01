import Foundation
import Network

/// Reads one HTTP/1.1 request out of raw bytes. Pure, so it can be tested.
enum HTTPRequestParser {
    static let maxBytes = 1 << 20

    enum Result: Equatable {
        case incomplete
        case tooLarge
        case request(headers: [String: String], body: Data)
    }

    /// Header names come back lowercased.
    static func parse(_ buffer: Data) -> Result {
        guard let range = buffer.range(of: Data("\r\n\r\n".utf8)) else {
            return buffer.count > maxBytes ? .tooLarge : .incomplete
        }
        let head = String(data: buffer.subdata(in: buffer.startIndex..<range.lowerBound), encoding: .utf8) ?? ""
        var headers: [String: String] = [:]
        for line in head.components(separatedBy: "\r\n").dropFirst() {
            let parts = line.split(separator: ":", maxSplits: 1)
            if parts.count == 2 {
                headers[parts[0].lowercased()] = parts[1].trimmingCharacters(in: .whitespaces)
            }
        }
        let length = Int(headers["content-length"] ?? "") ?? 0
        if length < 0 || length > maxBytes { return .tooLarge }
        let start = range.upperBound
        guard buffer.endIndex - start >= length else { return .incomplete }
        return .request(headers: headers, body: buffer.subdata(in: start..<(start + length)))
    }
}

/// Minimal HTTP/1.1: reads one request, checks it, hands over the body, writes one JSON reply.
final class HTTPConnection {
    private let conn: NWConnection
    private var buffer = Data()
    private let authorize: ([String: String]) -> Bool
    private let onRequest: (Data, @escaping (String) -> Void) -> Void
    private var giveUp: DispatchWorkItem?

    init(_ conn: NWConnection,
         authorize: @escaping ([String: String]) -> Bool,
         onRequest: @escaping (Data, @escaping (String) -> Void) -> Void) {
        self.conn = conn
        self.authorize = authorize
        self.onRequest = onRequest
    }

    func start() {
        conn.start(queue: .main)
        // A client that never finishes sending its request must not hold the connection forever.
        let w = DispatchWorkItem { [conn] in conn.cancel() }
        giveUp = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: w)
        read()
    }

    private func read() {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [self] data, _, done, error in
            if let data = data { buffer.append(data) }
            switch HTTPRequestParser.parse(buffer) {
            case .request(let headers, let body):
                giveUp?.cancel()
                guard authorize(headers) else { reply(status: "403 Forbidden", json: "{}"); return }
                onRequest(body) { json in self.reply(status: "200 OK", json: json) }
                return
            case .tooLarge:
                reply(status: "413 Payload Too Large", json: "{}")
                return
            case .incomplete:
                break
            }
            if done || error != nil {
                conn.cancel()
                return
            }
            read()
        }
    }

    private func reply(status: String, json: String) {
        let body = Data(json.utf8)
        let head = "HTTP/1.1 \(status)\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        let c = conn
        c.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in c.cancel() })
    }
}
