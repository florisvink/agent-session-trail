import AppKit
import Foundation

/// Caches parsed sessions by file path + modification date + size so refreshes only re-parse what changed.
final class ParseCache: @unchecked Sendable {
    private struct Entry { let stamp: String; let sessions: [Session] }
    private var entries: [String: Entry] = [:]
    private let lock = NSLock()

    func get(_ key: String, stamp: String) -> [Session]? {
        lock.lock(); defer { lock.unlock() }
        guard let e = entries[key], e.stamp == stamp else { return nil }
        return e.sessions
    }

    func set(_ key: String, stamp: String, sessions: [Session]) {
        lock.lock(); defer { lock.unlock() }
        entries[key] = Entry(stamp: stamp, sessions: sessions)
    }

    static func stamp(_ urls: [URL]) -> String {
        urls.map { url in
            let v = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            return "\(v?.contentModificationDate?.timeIntervalSince1970 ?? 0)-\(v?.fileSize ?? 0)"
        }.joined(separator: "|")
    }
}

enum Loader {
    private struct Job { let key: String; let stampURLs: [URL]; let parse: () -> [Session] }

    static func loadAll(cache: ParseCache) -> [Session] {
        var jobs: [Job] = []
        for url in CopilotSource.sessionFiles() {
            let yaml = url.deletingLastPathComponent().appendingPathComponent("workspace.yaml")
            jobs.append(Job(key: url.path, stampURLs: [url, yaml]) { CopilotSource.parse(url).map { [$0] } ?? [] })
        }
        for url in ClaudeSource.sessionFiles() {
            jobs.append(Job(key: url.path, stampURLs: [url]) { ClaudeSource.parse(url).map { [$0] } ?? [] })
        }
        for (profile, url) in HermesSource.databases() {
            let wal = URL(fileURLWithPath: url.path + "-wal")
            jobs.append(Job(key: url.path, stampURLs: [url, wal]) { HermesSource.parse(url, profile: profile) })
        }

        let results = UnsafeResults(count: jobs.count)
        DispatchQueue.concurrentPerform(iterations: jobs.count) { i in
            let job = jobs[i]
            let stamp = ParseCache.stamp(job.stampURLs)
            if let cached = cache.get(job.key, stamp: stamp) {
                results.set(i, cached)
            } else {
                let parsed = job.parse()
                cache.set(job.key, stamp: stamp, sessions: parsed)
                results.set(i, parsed)
            }
        }
        return results.all.flatMap { $0 }.sorted { $0.updated > $1.updated }
    }

    private final class UnsafeResults: @unchecked Sendable {
        private var storage: [[Session]]
        private let lock = NSLock()
        init(count: Int) { storage = Array(repeating: [], count: count) }
        func set(_ i: Int, _ v: [Session]) { lock.lock(); storage[i] = v; lock.unlock() }
        var all: [[Session]] { lock.lock(); defer { lock.unlock() }; return storage }
    }
}

@MainActor
final class SessionStore: ObservableObject {
    @Published private(set) var sessions: [Session] = []
    @Published private(set) var isLoading = false
    @Published private(set) var lastLoaded: Date?

    private let cache = ParseCache()
    private var pendingReload = false
    private var activationObserver: NSObjectProtocol?

    init() {
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.reload() }
        }
    }

    func reload() {
        guard !isLoading else { pendingReload = true; return }
        isLoading = true
        let cache = cache
        Task {
            let loaded = await Task.detached(priority: .userInitiated) { Loader.loadAll(cache: cache) }.value
            self.sessions = loaded
            self.lastLoaded = Date()
            self.isLoading = false
            if self.pendingReload {
                self.pendingReload = false
                self.reload()
            }
        }
    }

    func session(id: String?) -> Session? {
        guard let id else { return nil }
        return sessions.first { $0.id == id }
    }
}
