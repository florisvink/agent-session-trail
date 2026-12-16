import AppKit
import SwiftUI

struct TrailView: View {
    let session: Session

    @AppStorage("promptsOnly") private var promptsOnly = false
    @AppStorage("previewLines") private var previewLines = 3
    @State private var selectedID: Int?
    @State private var expanded: Set<Int> = []
    @State private var filter: String
    @State private var visibleIDs: [Int] = []
    @State private var rulerHover: RulerHover?
    @FocusState.Binding private var focus: Pane?

    init(session: Session, initialFilter: String, focus: FocusState<Pane?>.Binding) {
        self.session = session
        self._focus = focus
        let hasHit = !initialFilter.isEmpty && session.turns.contains { Self.matches($0, initialFilter) }
        _filter = State(initialValue: hasHit ? initialFilter : "")
    }

    static func matches(_ t: Turn, _ q: String) -> Bool {
        t.prompt.localizedCaseInsensitiveContains(q) || t.responses.contains { $0.localizedCaseInsensitiveContains(q) }
    }

    private var query: String { filter.trimmed }

    var body: some View {
        let turns = query.isEmpty ? session.turns : session.turns.filter { Self.matches($0, query) }
        let hitIDs: Set<Int> = query.isEmpty ? [] : Set(turns.map(\.id))

        VStack(spacing: 0) {
            header(shown: turns.count)
            Divider()
            ScrollViewReader { proxy in
                HStack(spacing: 0) {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(turns) { turn in
                                TurnRow(
                                    turn: turn,
                                    agent: session.agent,
                                    promptsOnly: promptsOnly,
                                    previewLines: previewLines,
                                    isSelected: turn.id == selectedID,
                                    isExpanded: expanded.contains(turn.id),
                                    onToggle: { toggle(turn.id, proxy) }
                                )
                                .id(turn.id)
                                .onTapGesture {
                                    focus = .trail
                                    if selectedID == turn.id { toggle(turn.id, proxy) } else { selectedID = turn.id }
                                }
                                .contextMenu {
                                    Button("Copy Prompt") { copy(turn.prompt) }
                                    Button("Copy Response") { copy(turn.fullResponse) }
                                }
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .onScrollTargetVisibilityChange(idType: Int.self, threshold: 0.05) { visibleIDs = $0 }
                    .overlay {
                        if turns.isEmpty && !query.isEmpty {
                            ContentUnavailableView.search(text: query)
                        }
                    }
                    .focusable()
                    .focused($focus, equals: .trail)
                    .focusEffectDisabled()
                    .onKeyPress(phases: .down) { press in handleKey(press, turns: turns, proxy: proxy) }

                    Divider()
                    TurnRuler(turns: session.turns, selectedID: selectedID, hits: hitIDs, visibleIDs: visibleIDs,
                              hover: $rulerHover) { id in
                        jump(to: id, visible: turns, proxy: proxy)
                    }
                }
                // Drawn on the container, not the ruler: content of the AppKit-backed ScrollView would cover it otherwise.
                .overlay(alignment: .topTrailing) {
                    if let hover = rulerHover, session.turns.indices.contains(hover.index) {
                        RulerTooltip(number: hover.index + 1, prompt: session.turns[hover.index].prompt)
                            .offset(x: -26, y: hover.y)
                            .allowsHitTesting(false)
                    }
                }
            }
            Divider()
            footer
        }
        .navigationTitle(session.title)
        .onAppear {
            selectedID = session.turns.first?.id
        }
    }

    // MARK: Header & footer

    private func header(shown: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                AgentBadge(agent: session.agent, size: 20)
                Text(session.title)
                    .font(.title3.weight(.semibold))
                    .lineLimit(1)
            }
            HStack(spacing: 4) {
                Text(subtitle)
                    .lineLimit(1)
                if let source = session.source {
                    SourceTag(source: source, agent: session.agent)
                }
                Text(dateRange)
                    .lineLimit(1)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.leading, 28)
            .help(session.cwd)
            HStack(spacing: 10) {
                TextField("Filter this chat  ( / )", text: $filter)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 240)
                    .focused($focus, equals: .filter)
                    .onSubmit { focus = .trail }
                    .onExitCommand { filter = ""; focus = .trail }
                Picker("Mode", selection: $promptsOnly) {
                    Text("Prompts only").tag(true)
                    Text("With previews").tag(false)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                if !promptsOnly {
                    Stepper("\(previewLines) lines", value: $previewLines, in: 1...12)
                        .fixedSize()
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if !query.isEmpty {
                    Text("\(shown) of \(session.turns.count)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Button(allExpanded ? "Collapse all" : "Expand all") { toggleAll() }
            }
            .padding(.top, 4)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var subtitle: String {
        "\(session.project) · \(session.agent.displayName)"
    }

    private var dateRange: String {
        let f = Date.FormatStyle().day().month(.abbreviated).hour().minute()
        return "· \(session.turns.count) prompts · \(session.created.formatted(f)) → \(session.updated.formatted(f))"
    }

    private var footer: some View {
        HStack(spacing: 14) {
            KeyHint(keys: ["↑", "↓"], alt: ["j", "k"], label: "previous/next prompt")
            KeyHint(keys: ["space"], label: "expand")
            KeyHint(keys: ["1", "2"], label: "mode")
            KeyHint(keys: ["g", "G"], label: "first/last")
            KeyHint(keys: ["/"], label: "filter")
            KeyHint(keys: ["←", "→"], label: "list/chat")
            Text("hover the ruler to peek, click to jump")
            Spacer()
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
    }

    // MARK: Actions

    private var allExpanded: Bool { !session.turns.isEmpty && expanded.count == session.turns.count }

    private func toggleAll() {
        expanded = allExpanded ? [] : Set(session.turns.map(\.id))
    }

    private func toggle(_ id: Int, _ proxy: ScrollViewProxy) {
        selectedID = id
        if expanded.contains(id) {
            expanded.remove(id)
        } else {
            expanded.insert(id)
            // Keep the top of a freshly expanded (possibly very long) response in view.
            DispatchQueue.main.async { proxy.scrollTo(id, anchor: .top) }
        }
    }

    private func move(to id: Int, _ proxy: ScrollViewProxy, anchor: UnitPoint? = nil) {
        selectedID = id
        withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(id, anchor: anchor) }
    }

    private func jump(to id: Int, visible: [Turn], proxy: ScrollViewProxy) {
        focus = .trail
        if !visible.contains(where: { $0.id == id }) { filter = "" }
        selectedID = id
        DispatchQueue.main.async { proxy.scrollTo(id, anchor: .center) }
    }

    private func handleKey(_ press: KeyPress, turns: [Turn], proxy: ScrollViewProxy) -> KeyPress.Result {
        if press.modifiers.contains(.command) { return .ignored }
        let ids = turns.map(\.id)
        guard !ids.isEmpty else { return .ignored }
        let current = selectedID.flatMap { ids.firstIndex(of: $0) }
        let key = press.key
        let c = press.characters

        if key == .downArrow || c == "j" {
            move(to: ids[min(ids.count - 1, (current ?? -1) + 1)], proxy)
        } else if key == .upArrow || c == "k" {
            move(to: ids[max(0, (current ?? 1) - 1)], proxy)
        } else if key == .pageDown {
            move(to: ids[min(ids.count - 1, (current ?? 0) + 10)], proxy)
        } else if key == .pageUp {
            move(to: ids[max(0, (current ?? 0) - 10)], proxy)
        } else if key == .space || key == .return {
            if let id = selectedID ?? ids.first { toggle(id, proxy) }
        } else if key == .home || c == "g" {
            move(to: ids[0], proxy, anchor: .top)
        } else if key == .end || c == "G" {
            move(to: ids[ids.count - 1], proxy, anchor: .bottom)
        } else if c == "1" {
            promptsOnly = true
        } else if c == "2" {
            promptsOnly = false
        } else if c == "e" {
            toggleAll()
        } else if c == "/" {
            focus = .filter
        } else if key == .leftArrow {
            focus = .sessions
        } else if key == .escape, !filter.isEmpty {
            filter = ""
        } else {
            return .ignored
        }
        return .handled
    }

    private func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }
}

// MARK: - Turn row

struct TurnRow: View {
    let turn: Turn
    let agent: Agent
    let promptsOnly: Bool
    let previewLines: Int
    let isSelected: Bool
    let isExpanded: Bool
    let onToggle: () -> Void

    private static let markerWidth: CGFloat = 22

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            gutter
            VStack(alignment: .leading, spacing: 6) {
                promptBlock
                if isExpanded || !promptsOnly { replyBlock }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onToggle) {
                Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.tertiary)
            .help(isExpanded ? "Collapse (space)" : "Expand (space)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, promptsOnly && !isExpanded ? 5 : 9)
        .background(isSelected ? Color.primary.opacity(0.05) : Color.clear)
        .overlay(alignment: .leading) {
            if isSelected { Rectangle().fill(Color.accentColor).frame(width: 3) }
        }
        .overlay(alignment: .bottom) { Divider().opacity(0.5) }
        .contentShape(Rectangle())
    }

    private var gutter: some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text("\(turn.id + 1)")
                .font(.system(.caption, design: .monospaced).weight(isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? Color.accentColor : .secondary)
            if let d = turn.date {
                Text(d.formatted(.dateTime.hour().minute()))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .help(d.formatted(date: .complete, time: .standard))
            }
        }
        .frame(width: 40, alignment: .trailing)
    }

    private var promptBlock: some View {
        HStack(alignment: .top, spacing: 8) {
            Capsule()
                .fill(Color.accentColor)
                .frame(width: Self.markerWidth, height: 12)
                .padding(.top, 5)
                .help("You")
            Group {
                if isExpanded {
                    Text(turn.prompt).textSelection(.enabled)
                } else {
                    Text(Markdown.render(TextUtil.preview(turn.prompt, maxChars: 600)))
                        .lineLimit(promptsOnly ? 1 : 2)
                }
            }
            .fontWeight(.semibold)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.10)))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor.opacity(0.25)))
        }
    }

    private var replyBlock: some View {
        HStack(alignment: .top, spacing: 8) {
            AgentBadge(agent: agent, size: 18)
                .padding(.horizontal, (Self.markerWidth - 18) / 2)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 4) {
                if isExpanded {
                    ExpandedResponse(turn: turn)
                } else {
                    let preview = TextUtil.preview(turn.finalResponse)
                    Text(preview.isEmpty ? AttributedString("(no text response)") : Markdown.render(preview))
                        .italic(preview.isEmpty)
                        .foregroundStyle(.secondary)
                        .lineLimit(previewLines)
                }
                if turn.toolCalls > 0 || turn.responses.count > 1 {
                    Label("\(turn.toolCalls) tool calls · \(turn.responses.count) messages", systemImage: "gearshape")
                        .labelStyle(.titleAndIcon)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.leading, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .leading) {
                Rectangle().fill(agent.color.opacity(0.55)).frame(width: 2)
            }
        }
    }
}

struct ExpandedResponse: View {
    let turn: Turn
    @State private var showAll = false
    private let cap = 40_000

    var body: some View {
        let responses = turn.responses.filter { !$0.isEmpty }
        let total = turn.responseSize
        let shown = showAll || total <= cap ? responses : capped(responses)

        VStack(alignment: .leading, spacing: 8) {
            if responses.isEmpty {
                Text("(no text response)").italic().foregroundStyle(.secondary)
            }
            ForEach(Array(shown.enumerated()), id: \.offset) { i, text in
                if i > 0 { DashedDivider() }
                MarkdownView(text)
                    .foregroundStyle(i == shown.count - 1 ? .primary : .secondary)
            }
            if !showAll && total > cap {
                Button("Show everything (\(total / 1000)k characters)") { showAll = true }
                    .buttonStyle(.link)
            }
        }
    }

    /// Always keeps the final answer; trims earlier narration once over the cap.
    private func capped(_ responses: [String]) -> [String] {
        guard let last = responses.last else { return [] }
        var budget = max(0, cap - last.utf8.count)
        var head: [String] = []
        for r in responses.dropLast() {
            if budget <= 0 { break }
            head.append(r.utf8.count <= budget ? r : String(r.prefix(budget)) + " …")
            budget -= r.utf8.count
        }
        let tail = last.utf8.count <= cap ? last : String(last.prefix(cap)) + " …"
        return head + [tail]
    }
}

enum Markdown {
    private static let inlineOptions = AttributedString.MarkdownParsingOptions(
        interpretedSyntax: .inlineOnlyPreservingWhitespace,
        failurePolicy: .returnPartiallyParsedIfPossible
    )

    static func render(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: inlineOptions)) ?? AttributedString(s)
    }
}

struct DashedDivider: View {
    var body: some View {
        Line()
            .stroke(style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            .foregroundStyle(.quaternary)
            .frame(height: 1)
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            Path { p in
                p.move(to: CGPoint(x: 0, y: rect.midY))
                p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            }
        }
    }
}

struct KeyHint: View {
    let keys: [String]
    var alt: [String] = []
    let label: String

    var body: some View {
        HStack(spacing: 3) {
            ForEach(keys, id: \.self) { KeyCap(text: $0) }
            if !alt.isEmpty {
                Text("/")
                ForEach(alt, id: \.self) { KeyCap(text: $0) }
            }
            Text(label)
        }
    }
}

struct KeyCap: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 10, design: .monospaced))
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.primary.opacity(0.15)))
            .foregroundStyle(.primary)
    }
}

// MARK: - Ruler / minimap

struct TurnRuler: View {
    let turns: [Turn]
    let selectedID: Int?
    let hits: Set<Int>
    let visibleIDs: [Int]
    @Binding var hover: RulerHover?
    let onPick: (Int) -> Void

    var body: some View {
        GeometryReader { geo in
            let height = geo.size.height
            let n = max(turns.count, 1)
            ZStack(alignment: .topLeading) {
                Canvas { ctx, size in
                    for (i, t) in turns.enumerated() {
                        let y = (CGFloat(i) + 0.5) / CGFloat(n) * size.height
                        let selected = t.id == selectedID
                        let h: CGFloat = selected ? 4 : 2
                        let inset: CGFloat = selected ? 2 : 4
                        let color: Color = selected ? .accentColor
                            : hits.contains(t.id) ? .yellow
                            : t.responseSize > 1500 ? .gray : .gray.opacity(0.4)
                        let rect = CGRect(x: inset, y: y - h / 2, width: size.width - inset * 2, height: h)
                        ctx.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(color))
                    }
                }
                if let lo = visibleIDs.min(), let hi = visibleIDs.max() {
                    RoundedRectangle(cornerRadius: 3)
                        .strokeBorder(Color.accentColor.opacity(0.35), lineWidth: 1.5)
                        .frame(height: max(6, CGFloat(hi - lo + 1) / CGFloat(n) * height))
                        .offset(y: CGFloat(lo) / CGFloat(n) * height)
                        .padding(.horizontal, 1)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let p):
                    hover = RulerHover(index: index(at: p.y, height: height), y: min(max(0, p.y - 14), height - 50))
                case .ended:
                    hover = nil
                }
            }
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                guard !turns.isEmpty else { return }
                onPick(turns[index(at: v.location.y, height: height)].id)
            })
        }
        .frame(width: 18)
        .background(Color.primary.opacity(0.02))
        .zIndex(1)
    }

    private func index(at y: CGFloat, height: CGFloat) -> Int {
        guard height > 0, !turns.isEmpty else { return 0 }
        return min(turns.count - 1, max(0, Int(y / height * CGFloat(turns.count))))
    }
}

struct RulerHover: Equatable {
    let index: Int
    let y: CGFloat
}

struct RulerTooltip: View {
    let number: Int
    let prompt: String

    var body: some View {
        (Text("#\(number) ").foregroundStyle(Color(red: 0.6, green: 0.76, blue: 1)).bold()
            + Text(TextUtil.oneLine(prompt, max: 160)))
            .font(.caption)
            .foregroundStyle(.white)
            .lineLimit(3)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(width: 340, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 7).fill(Color.black.opacity(0.85)))
            .shadow(radius: 6, y: 3)
    }
}
