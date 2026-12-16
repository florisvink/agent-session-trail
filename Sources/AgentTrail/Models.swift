import Foundation
import SwiftUI

enum Agent: String, CaseIterable, Identifiable, Sendable {
    case copilot, claude, hermes

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .copilot: "GitHub Copilot"
        case .claude: "Claude Code"
        case .hermes: "Hermes"
        }
    }

    var shortName: String {
        switch self {
        case .copilot: "Copilot"
        case .claude: "Claude"
        case .hermes: "Hermes"
        }
    }

    var color: Color {
        switch self {
        case .copilot: .purple
        case .claude: Color(red: 0.851, green: 0.467, blue: 0.341) // Claude brand #D97757
        case .hermes: .teal
        }
    }

    var symbol: String {
        switch self {
        case .copilot: "chevron.left.forwardslash.chevron.right"
        case .claude: "asterisk"
        case .hermes: "bolt.horizontal"
        }
    }
}

struct Turn: Identifiable, Sendable {
    let id: Int
    var prompt: String
    var date: Date?
    var responses: [String] = []
    var toolCalls: Int = 0
    /// Total UTF-8 size of all responses, computed once in `Session.finalize()`.
    var responseSize: Int = 0

    /// The last non-empty assistant text is usually the actual answer; earlier ones are narration.
    var finalResponse: String {
        responses.last(where: { !$0.isEmpty }) ?? ""
    }

    var fullResponse: String {
        responses.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }
}

struct Session: Identifiable, Sendable {
    let id: String
    let agent: Agent
    var title: String
    var cwd: String
    var created: Date
    var updated: Date
    var turns: [Turn]
    var searchBlob: String = ""
    /// Hermes profile name; for Hermes the profile, not the folder, is the meaningful project.
    var profile: String? = nil
    /// Which client started the chat, e.g. "CLI", "Desktop" (Claude) or "App" (Copilot). Nil for Hermes.
    var source: String? = nil

    static let cliSource = "CLI"

    /// The Hermes profile, or the repo for coding agents. Worktree checkouts (Claude `.claude/worktrees/x`,
    /// Copilot `copilot-worktrees/<repo>/x`) are grouped under their repo.
    /// Same-named projects merge across agents, ignoring case (e.g. a Hermes profile and a repo folder).
    var projectKey: String { project.lowercased() }

    var project: String {
        if let profile, !profile.isEmpty { return profile }
        guard !cwd.isEmpty else { return "—" }
        let parts = cwd.split(separator: "/").map(String.init)
        if let i = parts.firstIndex(of: "worktrees"), i >= 2, parts[i - 1] == ".claude" {
            return parts[i - 2]
        }
        if let i = parts.firstIndex(of: "copilot-worktrees"), i + 1 < parts.count {
            return parts[i + 1]
        }
        return parts.last ?? cwd
    }

    mutating func finalize() {
        if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            title = turns.first.map { TextUtil.oneLine($0.prompt, max: 80) } ?? "(untitled)"
        }
        var blob = title + "\n" + cwd + "\n" + project
        for i in turns.indices {
            turns[i].responseSize = turns[i].responses.reduce(0) { $0 + $1.utf8.count }
        }
        for t in turns {
            blob += "\n" + t.prompt
            blob += "\n" + t.fullResponse
        }
        searchBlob = blob.lowercased()
    }
}

enum TextUtil {
    static func oneLine(_ s: String, max: Int) -> String {
        let collapsed = s.split(whereSeparator: \.isNewline).joined(separator: " ")
        return collapsed.count > max ? String(collapsed.prefix(max)) + "…" : collapsed
    }

    /// Cheap preview: drops blank lines and code fences and caps length so SwiftUI never lays out megabytes of text.
    static func preview(_ s: String, maxChars: Int = 1200) -> String {
        var lines: [String] = []
        var count = 0
        for line in s.split(separator: "\n", omittingEmptySubsequences: true) {
            var t = line.trimmingCharacters(in: .whitespaces)
            if t.isEmpty || t.hasPrefix("```") { continue }
            // Headings and quotes add noise in a few-line preview; inline markdown is rendered by the view.
            if t.hasPrefix("#") { t = String(t.drop(while: { $0 == "#" })).trimmingCharacters(in: .whitespaces) }
            if t.hasPrefix(">") { t = String(t.dropFirst()).trimmingCharacters(in: .whitespaces) }
            if t.hasPrefix("- ") || t.hasPrefix("* ") { t = "• " + t.dropFirst(2) }
            if t.hasPrefix("|") {
                // Table rows read as "a · b · c"; the |---| separator row is dropped.
                let cells = t.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                if cells.allSatisfy({ $0.allSatisfy { "-: ".contains($0) } }) { continue }
                t = cells.joined(separator: " · ")
            }
            if t.isEmpty { continue }
            lines.append(t)
            count += t.count
            if count > maxChars { break }
        }
        return lines.joined(separator: "\n")
    }
}
