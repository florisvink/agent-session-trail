import Foundation
import SQLite3

/// Reads Hermes sessions from ~/.hermes/state.db and ~/.hermes/profiles/<name>/state.db (opened read-only).
enum HermesSource {
    static var root: URL { homeDir.appendingPathComponent(".hermes") }

    static func databases() -> [(profile: String?, url: URL)] {
        let fm = FileManager.default
        var out: [(String?, URL)] = []
        let main = root.appendingPathComponent("state.db")
        if fm.fileExists(atPath: main.path) { out.append((nil, main)) }
        let profiles = root.appendingPathComponent("profiles")
        for dir in (try? fm.contentsOfDirectory(at: profiles, includingPropertiesForKeys: nil)) ?? [] {
            let db = dir.appendingPathComponent("state.db")
            if fm.fileExists(atPath: db.path) { out.append((dir.lastPathComponent, db)) }
        }
        return out
    }

    /// Hermes injects background-process results as user messages: "[IMPORTANT: Background process … completed"
    /// or, batched, "[IMPORTANT: 3 background process results arrived …".
    static func isProcessNotification(_ content: String) -> Bool {
        content.hasPrefix("[IMPORTANT:") && content.prefix(120).range(of: "background process", options: .caseInsensitive) != nil
    }

    static func parse(_ url: URL, profile: String?) -> [Session] {
        var db: OpaquePointer?
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else { return [] }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 2000)

        var sessions: [String: Session] = [:]
        var order: [String] = []
        let sessionRow: (OpaquePointer) -> Void = { stmt in
            let id = text(stmt, 0)
            let title = text(stmt, 1)
            sessions[id] = Session(
                id: "hermes:\(profile ?? "default"):\(id)",
                agent: .hermes,
                title: title,
                cwd: text(stmt, 2),
                created: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 3)),
                updated: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 4)),
                turns: [],
                profile: profile
            )
            order.append(id)
        }
        let sessionQueries = [
            """
            SELECT id, COALESCE(title, display_name, ''), COALESCE(cwd, ''), started_at,
                   COALESCE(last_activity_at, ended_at, started_at)
            FROM sessions WHERE parent_session_id IS NULL AND source <> 'subagent'
            """,
            "SELECT id, COALESCE(title, ''), '', started_at, COALESCE(ended_at, started_at) FROM sessions",
        ]
        for sql in sessionQueries where query(db, sql, sessionRow) { break }

        let messageRow: (OpaquePointer) -> Void = { stmt in
            let sid = text(stmt, 0)
            guard var s = sessions[sid] else { return }
            let role = text(stmt, 1)
            let content = text(stmt, 2).trimmed
            let date = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 4))
            if role == "user" {
                // Hermes injects background-process notifications as user messages; they aren't the user's input.
                if content.isEmpty || isProcessNotification(content) { return }
                s.turns.append(Turn(id: s.turns.count, prompt: content, date: date))
            } else {
                if s.turns.isEmpty { s.turns.append(Turn(id: 0, prompt: "(session start)", date: date)) }
                if !content.isEmpty { s.turns[s.turns.count - 1].responses.append(content) }
                let calls = text(stmt, 3)
                if !calls.isEmpty, let arr = try? JSONSerialization.jsonObject(with: Data(calls.utf8)) as? [Any] {
                    s.turns[s.turns.count - 1].toolCalls += arr.count
                }
            }
            sessions[sid] = s
        }
        let columns = "SELECT session_id, role, COALESCE(content, ''), COALESCE(tool_calls, ''), timestamp FROM messages"
        let order_ = "ORDER BY session_id, timestamp, id"
        // Older Hermes schemas (e.g. in profiles) may lack the compaction columns.
        if !query(db, "\(columns) WHERE (active = 1 OR compacted = 1) AND _compressed_summary = 0 AND role IN ('user','assistant') \(order_)", messageRow) {
            query(db, "\(columns) WHERE role IN ('user','assistant') \(order_)", messageRow)
        }

        return order.compactMap { id in
            guard var s = sessions[id], !s.turns.isEmpty else { return nil }
            s.finalize()
            return s
        }
    }

    @discardableResult
    private static func query(_ db: OpaquePointer, _ sql: String, _ row: (OpaquePointer) -> Void) -> Bool {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return false }
        defer { sqlite3_finalize(stmt) }
        while sqlite3_step(stmt) == SQLITE_ROW { row(stmt) }
        return true
    }

    private static func text(_ stmt: OpaquePointer, _ col: Int32) -> String {
        guard let c = sqlite3_column_text(stmt, col) else { return "" }
        return String(cString: c)
    }
}
