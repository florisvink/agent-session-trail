import AppKit
import SwiftUI

// MARK: - Model

indirect enum MDBlock {
    case heading(level: Int, text: String)
    case paragraph(String)
    case list([MDListItem])
    case code(language: String, text: String)
    case quote([MDBlock])
    case table(header: [String], alignments: [HorizontalAlignment], rows: [[String]])
    case rule
}

struct MDListItem {
    let level: Int
    let marker: String
    let text: String
}

// MARK: - Parser

/// A small line-based parser for the Markdown agents actually produce (GFM-ish).
/// Inline formatting (bold, italic, code, links) is left to `AttributedString(markdown:)`.
enum MDParser {
    static func parse(_ text: String) -> [MDBlock] {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var blocks: [MDBlock] = []
        var paragraph: [String] = []
        var i = 0

        func flushParagraph() {
            if !paragraph.isEmpty {
                blocks.append(.paragraph(paragraph.joined(separator: "\n")))
                paragraph.removeAll()
            }
        }

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                flushParagraph()
                i += 1
                continue
            }

            // Fenced code
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                flushParagraph()
                let fence = String(trimmed.prefix(3))
                let language = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                var code: [String] = []
                i += 1
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(fence) {
                    code.append(lines[i])
                    i += 1
                }
                i += 1 // closing fence
                blocks.append(.code(language: language, text: code.joined(separator: "\n")))
                continue
            }

            // Heading
            if trimmed.hasPrefix("#") {
                let hashes = trimmed.prefix(while: { $0 == "#" }).count
                let rest = trimmed.dropFirst(hashes)
                if hashes <= 6, rest.isEmpty || rest.hasPrefix(" ") {
                    flushParagraph()
                    blocks.append(.heading(level: hashes, text: rest.trimmingCharacters(in: .whitespaces)))
                    i += 1
                    continue
                }
            }

            // Horizontal rule (checked before lists so "---" / "* * *" aren't bullets)
            if isRule(trimmed) {
                flushParagraph()
                blocks.append(.rule)
                i += 1
                continue
            }

            // Table: a row followed by a separator row
            if trimmed.contains("|"), i + 1 < lines.count, let aligns = separatorAlignments(lines[i + 1]) {
                flushParagraph()
                let header = cells(trimmed)
                var rows: [[String]] = []
                i += 2
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    guard !t.isEmpty, t.contains("|") else { break }
                    rows.append(cells(t))
                    i += 1
                }
                let columns = max(header.count, aligns.count)
                func pad(_ r: [String]) -> [String] { r.count >= columns ? Array(r.prefix(columns)) : r + Array(repeating: "", count: columns - r.count) }
                let alignments = (0..<columns).map { $0 < aligns.count ? aligns[$0] : .leading }
                blocks.append(.table(header: pad(header), alignments: alignments, rows: rows.map(pad)))
                continue
            }

            // Blockquote
            if trimmed.hasPrefix(">") {
                flushParagraph()
                var inner: [String] = []
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    guard t.hasPrefix(">") else { break }
                    var content = t.dropFirst()
                    if content.hasPrefix(" ") { content = content.dropFirst() }
                    inner.append(String(content))
                    i += 1
                }
                blocks.append(.quote(parse(inner.joined(separator: "\n"))))
                continue
            }

            // List
            if listItem(line) != nil {
                flushParagraph()
                var items: [MDListItem] = []
                while i < lines.count {
                    let l = lines[i]
                    if let item = listItem(l) {
                        items.append(item)
                        i += 1
                    } else if !items.isEmpty, !l.trimmingCharacters(in: .whitespaces).isEmpty,
                              l.hasPrefix("  ") || l.hasPrefix("\t") {
                        // Continuation line of the previous item
                        let last = items.removeLast()
                        items.append(MDListItem(level: last.level, marker: last.marker,
                                                text: last.text + "\n" + l.trimmingCharacters(in: .whitespaces)))
                        i += 1
                    } else {
                        break
                    }
                }
                blocks.append(.list(items))
                continue
            }

            paragraph.append(line)
            i += 1
        }
        flushParagraph()
        return blocks
    }

    private static func isRule(_ t: String) -> Bool {
        let compact = t.replacingOccurrences(of: " ", with: "")
        guard compact.count >= 3, let c = compact.first, "-*_".contains(c) else { return false }
        return compact.allSatisfy { $0 == c }
    }

    private static let listRegex = try! NSRegularExpression(pattern: #"^(\s*)([-*+]|\d{1,3}[.)])\s+(.*)$"#)

    private static func listItem(_ line: String) -> MDListItem? {
        let range = NSRange(line.startIndex..., in: line)
        guard let m = listRegex.firstMatch(in: line, range: range),
              let indentR = Range(m.range(at: 1), in: line),
              let markerR = Range(m.range(at: 2), in: line),
              let textR = Range(m.range(at: 3), in: line) else { return nil }
        let indent = line[indentR].reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
        let level = min(indent / 2, 4)
        let raw = String(line[markerR])
        var text = String(line[textR])
        var marker: String
        if raw.first?.isNumber == true {
            marker = raw.replacingOccurrences(of: ")", with: ".")
        } else {
            marker = ["•", "◦", "▪︎"][level % 3]
        }
        // Task lists
        if text.hasPrefix("[ ] ") { marker = "☐"; text.removeFirst(4) }
        else if text.lowercased().hasPrefix("[x] ") { marker = "☑︎"; text.removeFirst(4) }
        return MDListItem(level: level, marker: marker, text: text)
    }

    private static func separatorAlignments(_ line: String) -> [HorizontalAlignment]? {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard t.contains("-"), t.allSatisfy({ "|:- \t".contains($0) }) else { return nil }
        let parts = cells(t)
        guard !parts.isEmpty, parts.allSatisfy({ $0.contains("-") }) else { return nil }
        return parts.map { p in
            let left = p.hasPrefix(":"), right = p.hasSuffix(":")
            return left && right ? .center : right ? .trailing : .leading
        }
    }

    /// Splits a table row on `|`, ignoring pipes inside inline code and escaped `\|`.
    private static func cells(_ row: String) -> [String] {
        var t = row.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("|") { t.removeFirst() }
        if t.hasSuffix("|") && !t.hasSuffix("\\|") { t.removeLast() }
        var out: [String] = []
        var current = ""
        var inCode = false
        var previous: Character = " "
        for ch in t {
            if ch == "`" { inCode.toggle() }
            if ch == "|" && !inCode && previous != "\\" {
                out.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(ch)
            }
            previous = ch
        }
        out.append(current.trimmingCharacters(in: .whitespaces))
        return out.map { $0.replacingOccurrences(of: "\\|", with: "|") }
    }
}

/// Parsing is cheap but SwiftUI re-evaluates bodies often; cache per string.
final class MDCache: @unchecked Sendable {
    static let shared = MDCache()
    private final class Box { let blocks: [MDBlock]; init(_ b: [MDBlock]) { blocks = b } }
    private let cache = NSCache<NSString, Box>()

    init() { cache.countLimit = 500 }

    func blocks(_ text: String) -> [MDBlock] {
        let key = text as NSString
        if let hit = cache.object(forKey: key) { return hit.blocks }
        let parsed = MDParser.parse(text)
        cache.setObject(Box(parsed), forKey: key)
        return parsed
    }
}

// MARK: - Views

struct MarkdownView: View {
    let blocks: [MDBlock]

    init(_ text: String) { blocks = MDCache.shared.blocks(text) }
    init(blocks: [MDBlock]) { self.blocks = blocks }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                MDBlockView(block: block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct MDBlockView: View {
    let block: MDBlock

    var body: some View {
        switch block {
        case .heading(let level, let text):
            inline(text)
                .font(headingFont(level))
                .padding(.top, level <= 2 ? 6 : 2)

        case .paragraph(let text):
            inline(text)

        case .list(let items):
            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(item.marker)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(minWidth: item.marker.count > 1 ? 20 : 10, alignment: .trailing)
                        inline(item.text)
                    }
                    .padding(.leading, CGFloat(item.level) * 18)
                }
            }

        case .code(let language, let text):
            CodeBlockView(language: language, code: text)

        case .quote(let inner):
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Color.secondary.opacity(0.35))
                    .frame(width: 3)
                AnyView(MarkdownView(blocks: inner))
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)

        case .table(let header, let alignments, let rows):
            TableBlockView(header: header, alignments: alignments, rows: rows)

        case .rule:
            Divider().padding(.vertical, 4)
        }
    }

    private func inline(_ s: String) -> some View {
        Text(Markdown.render(s))
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func headingFont(_ level: Int) -> Font {
        switch level {
        case 1: .title2.weight(.bold)
        case 2: .title3.weight(.semibold)
        case 3: .headline
        default: .subheadline.weight(.semibold)
        }
    }
}

private struct CodeBlockView: View {
    let language: String
    let code: String
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language.isEmpty ? "code" : language)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.tertiary)
                Spacer()
                Button(copied ? "Copied" : "Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code, forType: .string)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false }
                }
                .buttonStyle(.borderless)
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.top, 6)

            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: true, vertical: true)
                    .padding(.horizontal, 10)
                    .padding(.top, 4)
                    .padding(.bottom, 10)
            }
        }
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.08)))
    }
}

private struct TableBlockView: View {
    let header: [String]
    let alignments: [HorizontalAlignment]
    let rows: [[String]]

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
            GridRow {
                ForEach(header.indices, id: \.self) { c in
                    cell(header[c], column: c)
                        .fontWeight(.semibold)
                        .gridColumnAlignment(alignments[c])
                }
            }
            .background(Color.primary.opacity(0.06))
            ForEach(rows.indices, id: \.self) { r in
                Divider().gridCellUnsizedAxes(.horizontal)
                GridRow {
                    ForEach(rows[r].indices, id: \.self) { c in
                        cell(rows[r][c], column: c)
                    }
                }
                .background(r % 2 == 1 ? Color.primary.opacity(0.025) : Color.clear)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.12)))
        .fixedSize(horizontal: false, vertical: true)
    }

    private func cell(_ text: String, column: Int) -> some View {
        let align = alignments[column]
        return Text(Markdown.render(text))
            .textSelection(.enabled)
            .multilineTextAlignment(align == .trailing ? .trailing : align == .center ? .center : .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            // Fill the whole cell so row backgrounds form continuous stripes.
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: Alignment(horizontal: align, vertical: .center))
    }
}
