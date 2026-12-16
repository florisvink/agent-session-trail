import Foundation

/// Reads GitHub Copilot (CLI / app) sessions from ~/.copilot/session-state/<id>/events.jsonl
enum CopilotSource {
    static var root: URL { homeDir.appendingPathComponent(".copilot/session-state") }

    static func sessionFiles() -> [URL] {
        let fm = FileManager.default
        guard let dirs = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return [] }
        return dirs.map { $0.appendingPathComponent("events.jsonl") }
            .filter { fm.fileExists(atPath: $0.path) }
    }

    private static let userPrefix = Array("{\"type\":\"user.message\"".utf8)
    private static let assistantPrefix = Array("{\"type\":\"assistant.message\"".utf8)
    private static let startPrefix = Array("{\"type\":\"session.start\"".utf8)

    static func parse(_ url: URL) -> Session? {
        let dir = url.deletingLastPathComponent()
        let meta = workspaceYAML(dir.appendingPathComponent("workspace.yaml"))
        var turns: [Turn] = []
        var cwd = meta["cwd"] ?? ""
        var first: Date?
        var last: Date?

        JSONL.forEachLine(url) { line in
            let isUser = JSONL.hasPrefix(line, userPrefix)
            let isAssistant = !isUser && JSONL.hasPrefix(line, assistantPrefix)
            let isStart = !isUser && !isAssistant && cwd.isEmpty && JSONL.hasPrefix(line, startPrefix)
            guard isUser || isAssistant || isStart, let obj = JSONL.object(line),
                  let data = obj["data"] as? [String: Any] else { return }
            let date = DateParse.iso(obj["timestamp"])
            if let date { first = first ?? date; last = date }

            if isStart {
                cwd = ((data["context"] as? [String: Any])?["cwd"] as? String) ?? ""
            } else if isUser {
                guard let content = (data["content"] as? String)?.trimmed, !content.isEmpty else { return }
                turns.append(Turn(id: turns.count, prompt: content, date: date))
            } else {
                // Sub-agent output is nested under a tool call; keep only the main conversation.
                if data["parentToolCallId"] != nil { return }
                if turns.isEmpty { turns.append(Turn(id: 0, prompt: "(session start)", date: date)) }
                if let text = (data["content"] as? String)?.trimmed, !text.isEmpty {
                    turns[turns.count - 1].responses.append(text)
                }
                turns[turns.count - 1].toolCalls += (data["toolRequests"] as? [Any])?.count ?? 0
            }
        }

        guard !turns.isEmpty else { return nil }
        var s = Session(
            id: "copilot:" + dir.lastPathComponent,
            agent: .copilot,
            title: meta["name"] ?? "",
            cwd: cwd,
            created: DateParse.iso(meta["created_at"]) ?? first ?? .distantPast,
            updated: last ?? DateParse.iso(meta["updated_at"]) ?? .distantPast,
            turns: turns
        )
        s.source = sourceLabel(meta["client_name"])
        s.finalize()
        return s
    }

    /// `client_name` in workspace.yaml is set by the app hosting the Copilot runtime; the plain CLI leaves it
    /// empty or names itself.
    static func sourceLabel(_ client: String?) -> String {
        let c = (client ?? "").lowercased()
        if c.isEmpty || c.contains("cli") { return Session.cliSource }
        if c == "github/autopilot" { return "App" }
        if c.contains("vscode") || c.contains("vs-code") { return "VS Code" }
        return client!
    }

    /// workspace.yaml is flat `key: value`; a full YAML parser isn't needed.
    private static func workspaceYAML(_ url: URL) -> [String: String] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
        var out: [String: String] = [:]
        for line in text.split(separator: "\n") where !line.hasPrefix(" ") {
            guard let idx = line.firstIndex(of: ":") else { continue }
            var value = line[line.index(after: idx)...].trimmingCharacters(in: .whitespaces)
            if value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") { value = String(value.dropFirst().dropLast()) }
            out[String(line[..<idx])] = value
        }
        return out
    }
}
