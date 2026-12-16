import Foundation

/// Reads Claude Code transcripts from ~/.claude/projects/<project>/<session>.jsonl
enum ClaudeSource {
    static var root: URL { homeDir.appendingPathComponent(".claude/projects") }

    static func sessionFiles() -> [URL] {
        let fm = FileManager.default
        guard let projects = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return [] }
        return projects.flatMap { dir in
            ((try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.pathExtension == "jsonl" }
        }
    }

    private static let markers: [[UInt8]] = [
        "\"type\":\"user\"", "\"type\":\"assistant\"", "\"type\":\"custom-title\"", "\"type\":\"ai-title\"",
    ].map { Array($0.utf8) }

    static func parse(_ url: URL) -> Session? {
        var turns: [Turn] = []
        var customTitle = ""
        var aiTitle = ""
        var cwd = ""
        var entrypoint: String?
        var first: Date?
        var last: Date?

        JSONL.forEachLine(url) { line in
            guard markers.contains(where: { JSONL.contains(line, $0) }),
                  let obj = JSONL.object(line) else { return }
            if entrypoint == nil, let e = obj["entrypoint"] as? String, !e.isEmpty { entrypoint = e }
            switch obj["type"] as? String {
            case "custom-title":
                if let t = obj["customTitle"] as? String, !t.isEmpty { customTitle = t }
            case "ai-title":
                if let t = obj["aiTitle"] as? String, !t.isEmpty { aiTitle = t }
            case "user":
                if obj["isSidechain"] as? Bool == true { return }
                if cwd.isEmpty, let c = obj["cwd"] as? String { cwd = c }
                let date = DateParse.iso(obj["timestamp"])
                if let date { first = first ?? date; last = date }
                guard let prompt = userPrompt(obj) else { return }
                turns.append(Turn(id: turns.count, prompt: prompt, date: date))
            case "assistant":
                if obj["isSidechain"] as? Bool == true { return }
                if let date = DateParse.iso(obj["timestamp"]) { last = date }
                guard let msg = obj["message"] as? [String: Any],
                      let blocks = msg["content"] as? [[String: Any]] else { return }
                if turns.isEmpty { turns.append(Turn(id: 0, prompt: "(session start)", date: first)) }
                for b in blocks {
                    switch b["type"] as? String {
                    case "text":
                        if let t = (b["text"] as? String)?.trimmed, !t.isEmpty { turns[turns.count - 1].responses.append(t) }
                    case "tool_use":
                        turns[turns.count - 1].toolCalls += 1
                    default: break
                    }
                }
            default: break
            }
        }

        guard !turns.isEmpty else { return nil }
        let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        if cwd.isEmpty { cwd = url.deletingLastPathComponent().lastPathComponent.replacingOccurrences(of: "-", with: "/") }
        var s = Session(
            id: "claude:" + url.deletingPathExtension().lastPathComponent,
            agent: .claude,
            title: customTitle.isEmpty ? aiTitle : customTitle,
            cwd: cwd,
            created: first ?? mtime ?? .distantPast,
            updated: last ?? mtime ?? .distantPast,
            turns: turns
        )
        s.source = sourceLabel(entrypoint)
        s.finalize()
        return s
    }

    /// The first `entrypoint` in the transcript says where the chat was started. Transcripts from
    /// before the field existed can only come from the CLI.
    static func sourceLabel(_ entrypoint: String?) -> String {
        switch entrypoint {
        case nil, "cli": Session.cliSource
        case "claude-desktop": "Desktop"
        case "claude-vscode": "VS Code"
        case let e? where e.hasPrefix("sdk"): "SDK"
        case let e?: e
        }
    }

    private static func userPrompt(_ obj: [String: Any]) -> String? {
        if obj["isMeta"] as? Bool == true { return nil }
        let origin = (obj["origin"] as? [String: Any])?["kind"] as? String
        if let origin, origin != "human" { return nil }
        guard let msg = obj["message"] as? [String: Any] else { return nil }

        var text = ""
        if let s = msg["content"] as? String {
            text = s
        } else if let blocks = msg["content"] as? [[String: Any]] {
            if blocks.contains(where: { $0["type"] as? String == "tool_result" }) { return nil }
            var parts: [String] = []
            for b in blocks {
                switch b["type"] as? String {
                case "text": if let t = b["text"] as? String { parts.append(t) }
                case "image": parts.append("[image]")
                default: break
                }
            }
            text = parts.joined(separator: "\n")
        }
        return clean(text, fromHuman: origin == "human")
    }

    static func clean(_ raw: String, fromHuman: Bool) -> String? {
        var s = raw
        let noise = ["[Request interrupted", "This session is being continued", "<local-command-", "<bash-stdout>",
                     "<bash-stderr>", "<task-notification", "Caveat: The messages below"]
        if noise.contains(where: { s.hasPrefix($0) }) { return nil }
        s = s.removing(pattern: "<system-reminder>.*?</system-reminder>")
        // Claude desktop prepends hidden context (e.g. the artifact being viewed); the user's text follows it.
        s = s.removing(pattern: "<artifact-view-context[^>]*>.*?</artifact-view-context>")
        if let cmd = s.firstCapture("<command-name>(.*?)</command-name>") {
            let args = s.firstCapture("<command-args>(.*?)</command-args>") ?? ""
            s = (cmd + " " + args)
        } else if let bash = s.firstCapture("<bash-input>(.*?)</bash-input>") {
            s = "$ " + bash
        }
        s = s.removing(pattern: "</?pasted_content[^>]*>")
        s = s.trimmed
        if s.isEmpty { return nil }
        if !fromHuman && s.hasPrefix("<") { return nil }
        return s
    }
}
