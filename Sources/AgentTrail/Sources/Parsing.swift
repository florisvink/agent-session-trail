import Foundation

enum JSONL {
    /// Iterates lines of a (memory-mapped) file without decoding them, so callers can cheaply skip irrelevant lines.
    static func forEachLine(_ url: URL, _ body: (UnsafeRawBufferPointer) -> Void) {
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped) else { return }
        data.withUnsafeBytes { buf in
            guard let base = buf.baseAddress else { return }
            let n = buf.count
            var start = 0
            while start < n {
                let end: Int
                if let p = memchr(base + start, 0x0A, n - start) {
                    end = base.distance(to: UnsafeRawPointer(p))
                } else {
                    end = n
                }
                if end > start {
                    body(UnsafeRawBufferPointer(start: base + start, count: end - start))
                }
                start = end + 1
            }
        }
    }

    static func contains(_ line: UnsafeRawBufferPointer, _ needle: [UInt8]) -> Bool {
        guard let base = line.baseAddress, line.count >= needle.count else { return false }
        return needle.withUnsafeBytes { n in
            memmem(base, line.count, n.baseAddress!, n.count) != nil
        }
    }

    static func hasPrefix(_ line: UnsafeRawBufferPointer, _ prefix: [UInt8]) -> Bool {
        guard line.count >= prefix.count, let base = line.baseAddress else { return false }
        return prefix.withUnsafeBytes { p in memcmp(base, p.baseAddress!, p.count) == 0 }
    }

    static func object(_ line: UnsafeRawBufferPointer) -> [String: Any]? {
        guard let base = line.baseAddress else { return nil }
        let data = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: base), count: line.count, deallocator: .none)
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}

enum DateParse {
    nonisolated(unsafe) private static let fractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    nonisolated(unsafe) private static let plain = ISO8601DateFormatter()

    static func iso(_ any: Any?) -> Date? {
        guard let s = any as? String else { return nil }
        return fractional.date(from: s) ?? plain.date(from: s)
    }
}

extension String {
    func removing(pattern: String) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { return self }
        return re.stringByReplacingMatches(in: self, range: NSRange(startIndex..., in: self), withTemplate: "")
    }

    func firstCapture(_ pattern: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]),
              let m = re.firstMatch(in: self, range: NSRange(startIndex..., in: self)),
              m.numberOfRanges > 1, let r = Range(m.range(at: 1), in: self) else { return nil }
        return String(self[r])
    }

    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

let homeDir = FileManager.default.homeDirectoryForCurrentUser
