import Foundation
import Network
import Security

/// One permission request from Claude Code, waiting for a decision in the notch.
struct AgentRequest: Identifiable {
    let id = UUID()
    let tool: String
    let detail: String
    let project: String
    fileprivate let reply: (String) -> Void
}

/// A tiny local HTTP server (127.0.0.1 only). Claude Code's PermissionRequest hook
/// posts to it with curl and waits; the notch answers allow / deny / ask.
@MainActor
final class AgentModel: ObservableObject {
    static let port: UInt16 = 47823

    enum Decision { case allow, deny, ask }

    @Published private(set) var pending: [AgentRequest] = []
    @Published private(set) var hookInstalled = false
    @Published private(set) var status = ""

    private var listener: NWListener?

    init() {
        hookInstalled = Self.isHookInstalled()
        // Older installs have a hook script without the token; refresh it so it keeps working.
        if hookInstalled { try? Self.writeHookScript() }
    }

    // MARK: Request check

    static var tokenPath: String { NSHomeDirectory() + "/.drift/token" }

    /// Random secret shared with the hook script. A web page or other app can't guess it.
    static func loadOrCreateToken() throws -> String {
        let fm = FileManager.default
        if let t = try? String(contentsOfFile: tokenPath, encoding: .utf8), t.count >= 32 {
            return t.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw NSError(domain: "Drift", code: 2, userInfo: [NSLocalizedDescriptionKey: "No random bytes"])
        }
        let token = bytes.map { String(format: "%02x", $0) }.joined()
        try fm.createDirectory(atPath: NSHomeDirectory() + "/.drift", withIntermediateDirectories: true)
        fm.createFile(atPath: tokenPath, contents: Data(token.utf8), attributes: [.posixPermissions: 0o600])
        return token
    }

    /// Accept only our own hook: right token, no browser Origin, loopback Host (blocks DNS rebinding).
    static func isAuthorized(_ headers: [String: String], token: String) -> Bool {
        guard headers["origin"] == nil, headers["x-drift-token"] == token else { return false }
        let host = headers["host"] ?? ""
        return host == "127.0.0.1:\(port)" || host == "localhost:\(port)"
    }

    func start() {
        guard listener == nil, let port = NWEndpoint.Port(rawValue: Self.port) else { return }
        do {
            let params = NWParameters.tcp
            params.requiredInterfaceType = .loopback
            params.allowLocalEndpointReuse = true
            let l = try NWListener(using: params, on: port)
            l.newConnectionHandler = { [weak self] conn in
                DispatchQueue.main.async { self?.accept(conn) }
            }
            l.stateUpdateHandler = { [weak self] state in
                DispatchQueue.main.async {
                    if case .failed(let e) = state { self?.status = "Couldn't listen for Claude Code: \(e)" }
                }
            }
            l.start(queue: .main)
            listener = l
        } catch {
            status = "Couldn't listen for Claude Code: \(error.localizedDescription)"
        }
    }

    private func accept(_ conn: NWConnection) {
        guard let token = try? Self.loadOrCreateToken() else { conn.cancel(); return }
        let http = HTTPConnection(conn, authorize: { Self.isAuthorized($0, token: token) }) { [weak self] body, respond in
            DispatchQueue.main.async { self?.handle(body, respond) }
        }
        http.start()
    }

    private func handle(_ body: Data, _ respond: @escaping (String) -> Void) {
        let obj = ((try? JSONSerialization.jsonObject(with: body)) as? [String: Any]) ?? [:]
        guard obj["tool_name"] != nil || obj["hook_event_name"] != nil else {
            respond("{}")
            return
        }
        let tool = obj["tool_name"] as? String ?? "a tool"
        let input = obj["tool_input"] as? [String: Any] ?? [:]
        let cwd = obj["cwd"] as? String ?? ""
        let req = AgentRequest(tool: tool, detail: Self.describe(input),
                               project: cwd.isEmpty ? "" : URL(fileURLWithPath: cwd).lastPathComponent,
                               reply: respond)
        pending.append(req)
        let id = req.id
        // Fall back to the normal terminal prompt before the hook times out.
        DispatchQueue.main.asyncAfter(deadline: .now() + 110) { [weak self] in self?.resolve(id, .ask) }
    }

    func resolve(_ id: UUID, _ decision: Decision) {
        guard let i = pending.firstIndex(where: { $0.id == id }) else { return }
        let r = pending.remove(at: i)
        r.reply(Self.body(decision))
    }

    static func body(_ d: Decision) -> String {
        switch d {
        case .allow:
            return #"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}"#
        case .deny:
            return #"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"deny","message":"Denied from Drift"}}}"#
        case .ask:
            return "{}"
        }
    }

    static func describe(_ input: [String: Any]) -> String {
        for key in ["command", "file_path", "url", "pattern", "path", "query"] {
            if let s = input[key] as? String, !s.isEmpty { return s }
        }
        if let d = try? JSONSerialization.data(withJSONObject: input, options: [.sortedKeys]),
           let s = String(data: d, encoding: .utf8) {
            return String(s.prefix(500))
        }
        return ""
    }

    // MARK: Hook install

    static var hookPath: String { NSHomeDirectory() + "/.drift/claude-permission-hook.sh" }
    static var settingsPath: String { NSHomeDirectory() + "/.claude/settings.json" }

    static let hookScript = """
    #!/bin/bash
    # Drift: shows Claude Code permission requests in the notch.
    # If Drift isn't running, Claude Code asks in the terminal as usual.
    curl -s -m 115 -X POST -H 'Content-Type: application/json' -H 'Expect:' -H "X-Drift-Token: $(cat "$HOME/.drift/token" 2>/dev/null)" --data-binary @- http://127.0.0.1:47823/claude 2>/dev/null || echo '{}'

    """

    private static func writeHookScript() throws {
        let fm = FileManager.default
        _ = try loadOrCreateToken()
        try hookScript.write(toFile: hookPath, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hookPath)
    }

    func installHook() {
        do {
            let fm = FileManager.default
            try fm.createDirectory(atPath: NSHomeDirectory() + "/.drift", withIntermediateDirectories: true)
            try Self.writeHookScript()

            var root = try Self.readSettings()
            // Keep the first backup: later ones would already contain Drift's edit.
            let backup = Self.settingsPath + ".drift-backup"
            if fm.fileExists(atPath: Self.settingsPath), !fm.fileExists(atPath: backup) {
                try? fm.copyItem(atPath: Self.settingsPath, toPath: backup)
            }
            root = Self.addingHook(to: root)
            try Self.writeSettings(root)
            hookInstalled = true
            status = "Installed. Start a new Claude Code session to use it."
        } catch {
            status = "Install failed: \(error.localizedDescription)"
        }
    }

    func uninstallHook() {
        do {
            let root = Self.removingHook(from: try Self.readSettings())
            try Self.writeSettings(root)
            hookInstalled = false
            status = "Removed."
        } catch {
            status = "Remove failed: \(error.localizedDescription)"
        }
    }

    /// Adds Drift's PermissionRequest hook and leaves every other setting and hook alone.
    static func addingHook(to settings: [String: Any]) -> [String: Any] {
        var root = settings
        var hooks = root["hooks"] as? [String: Any] ?? [:]
        var list = (hooks["PermissionRequest"] as? [[String: Any]] ?? []).filter { !isDriftEntry($0) }
        let handler: [String: Any] = ["type": "command", "command": hookPath, "timeout": 120]
        list.append(["matcher": "*", "hooks": [handler]])
        hooks["PermissionRequest"] = list
        root["hooks"] = hooks
        return root
    }

    static func removingHook(from settings: [String: Any]) -> [String: Any] {
        var root = settings
        var hooks = root["hooks"] as? [String: Any] ?? [:]
        let list = (hooks["PermissionRequest"] as? [[String: Any]] ?? []).filter { !isDriftEntry($0) }
        if list.isEmpty { hooks.removeValue(forKey: "PermissionRequest") } else { hooks["PermissionRequest"] = list }
        if hooks.isEmpty { root.removeValue(forKey: "hooks") } else { root["hooks"] = hooks }
        return root
    }

    private static func isDriftEntry(_ entry: [String: Any]) -> Bool {
        let hs = entry["hooks"] as? [[String: Any]] ?? []
        return hs.contains { ($0["command"] as? String)?.contains("claude-permission-hook.sh") == true }
    }

    private static func readSettings() throws -> [String: Any] {
        guard FileManager.default.fileExists(atPath: settingsPath) else { return [:] }
        let data = try Data(contentsOf: URL(fileURLWithPath: settingsPath))
        if data.isEmpty { return [:] }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "Drift", code: 1, userInfo: [NSLocalizedDescriptionKey: "~/.claude/settings.json isn't a JSON object"])
        }
        return obj
    }

    private static func writeSettings(_ obj: [String: Any]) throws {
        try FileManager.default.createDirectory(atPath: NSHomeDirectory() + "/.claude", withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .withoutEscapingSlashes])
        try data.write(to: URL(fileURLWithPath: settingsPath), options: .atomic)
    }

    static func isHookInstalled() -> Bool {
        guard let root = try? readSettings(), let hooks = root["hooks"] as? [String: Any],
              let list = hooks["PermissionRequest"] as? [[String: Any]] else { return false }
        return list.contains { isDriftEntry($0) }
    }
}
