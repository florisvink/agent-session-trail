import Foundation

// Headless sanity check of the parsers against the real local data (read-only).
// Built and run by scripts/check-parsers.sh; not part of the app target.

let start = Date()
let sessions = Loader.loadAll(cache: ParseCache())
let elapsed = Date().timeIntervalSince(start)

print(String(format: "Loaded %d sessions in %.2fs", sessions.count, elapsed))
for agent in Agent.allCases {
    let s = sessions.filter { $0.agent == agent }
    let turns = s.reduce(0) { $0 + $1.turns.count }
    print("  \(agent.shortName.padding(toLength: 8, withPad: " ", startingAt: 0)) \(s.count) sessions, \(turns) turns")
    let bySource = Dictionary(grouping: s.compactMap(\.source), by: { $0 }).mapValues(\.count)
    if !bySource.isEmpty {
        print("           from " + bySource.sorted { $0.value > $1.value }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
    }
}

print("\nProjects:")
for (key, group) in Dictionary(grouping: sessions, by: \.projectKey).sorted(by: { $0.value.count > $1.value.count }) {
    let agents = Set(group.map(\.agent.shortName)).sorted().joined(separator: " + ")
    print("  \(key.padding(toLength: 24, withPad: " ", startingAt: 0)) \(group.count)\t\(agents)")
}

let allTurns = sessions.flatMap(\.turns)
let noText = allTurns.filter { $0.finalResponse.isEmpty }.count
print("\nTurns without a text response: \(noText) of \(allTurns.count)")

// Prompts that look like injected system content rather than user input — should stay near zero.
let suspicious = sessions.flatMap { s in s.turns.map { (s, $0) } }.filter { _, t in
    t.prompt.hasPrefix("<") || t.prompt.hasPrefix("[IMPORTANT") || t.prompt.hasPrefix("Caveat:")
}
print("Prompts that look injected: \(suspicious.count)")
for (s, t) in suspicious.prefix(5) {
    print("  \(s.agent.shortName) | \(s.title.prefix(40)) | #\(t.id + 1) \(TextUtil.oneLine(t.prompt, max: 70))")
}

if CommandLine.arguments.contains("--recent") {
    print("\nMost recent sessions:")
    for s in sessions.prefix(10) {
        print("  \(s.agent.shortName) | \(s.title.prefix(50)) | \(s.project) | \(s.turns.count) turns | id: \(s.id)")
    }
}
