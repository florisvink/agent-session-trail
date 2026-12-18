import SwiftUI

enum Pane: Hashable {
    case sessions, trail, search, filter
}

enum SidebarItem: Hashable {
    case all
    case agent(Agent)
    case source(Agent, String)
    case project(String)
}

struct ContentView: View {
    @EnvironmentObject private var store: SessionStore
    @State private var sidebar: SidebarItem? = .all
    @State private var selectedID: String?
    @AppStorage("lastSessionID") private var lastSessionID = ""
    @State private var query = ""
    @FocusState private var focus: Pane?
    @State private var didInitialFocus = false

    private var normalizedQuery: String { query.trimmed.lowercased() }

    private var scoped: [Session] {
        switch sidebar {
        case .agent(let a): store.sessions.filter { $0.agent == a }
        case .source(let a, let src): store.sessions.filter { $0.agent == a && $0.source == src }
        case .project(let key): store.sessions.filter { $0.projectKey == key }
        default: store.sessions
        }
    }

    private var filtered: [Session] {
        let q = normalizedQuery
        return q.isEmpty ? scoped : scoped.filter { $0.searchBlob.contains(q) }
    }

    /// Projects with the agents used in them, most-used agent first.
    private var projects: [(key: String, name: String, count: Int, agents: [Agent])] {
        Dictionary(grouping: store.sessions, by: \.projectKey)
            .map { key, sessions in
                let perAgent = Dictionary(grouping: sessions, by: \.agent).mapValues(\.count)
                let agents = perAgent.keys.sorted { perAgent[$0]! == perAgent[$1]! ? $0.rawValue < $1.rawValue : perAgent[$0]! > perAgent[$1]! }
                // Display the most common spelling among the merged sessions.
                let spellings = Dictionary(grouping: sessions, by: \.project).mapValues(\.count)
                let name = spellings.max { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value }?.key ?? key
                return (key, name, sessions.count, agents)
            }
            .sorted { $0.count == $1.count ? $0.name < $1.name : $0.count > $1.count }
    }

    /// Agents with at least one chat on this Mac; agents that aren't installed or never used stay hidden.
    private var agentsWithChats: [Agent] {
        Agent.allCases.filter { agent in store.sessions.contains { $0.agent == agent } }
    }

    /// Clients an agent's chats came from, most chats first. Shown even when there is only one,
    /// so it's always visible whether chats came from e.g. the CLI or the desktop app.
    private func sources(of agent: Agent) -> [(name: String, count: Int)] {
        let counts = Dictionary(grouping: store.sessions.filter { $0.agent == agent }.compactMap(\.source), by: { $0 })
            .mapValues(\.count)
        return counts.map { ($0.key, $0.value) }.sorted { $0.count == $1.count ? $0.name < $1.name : $0.count > $1.count }
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $sidebar) {
                Section("Agents") {
                    Label("All agents", systemImage: "tray.full")
                        .badge(store.sessions.count)
                        .tag(SidebarItem.all)
                    ForEach(agentsWithChats) { agent in
                        Label {
                            Text(agent.displayName)
                        } icon: {
                            AgentBadge(agent: agent, size: 16)
                        }
                        .badge(store.sessions.filter { $0.agent == agent }.count)
                        .tag(SidebarItem.agent(agent))
                        ForEach(sources(of: agent), id: \.name) { src in
                            Label {
                                Text(src.name)
                            } icon: {
                                Image(systemName: src.name == Session.cliSource ? "terminal" : "macwindow")
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.leading, 18)
                            .badge(src.count)
                            .tag(SidebarItem.source(agent, src.name))
                        }
                    }
                }
                Section("Projects") {
                    ForEach(projects, id: \.key) { p in
                        Label {
                            HStack(spacing: 6) {
                                Text(p.name).lineLimit(1)
                                Spacer(minLength: 4)
                                HStack(spacing: 3) {
                                    ForEach(p.agents) { AgentBadge(agent: $0, size: 13) }
                                }
                            }
                        } icon: {
                            Image(systemName: "folder")
                        }
                        .badge(p.count)
                            .tag(SidebarItem.project(p.key))
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 250)
        } content: {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search all chats", text: $query)
                        .textFieldStyle(.plain)
                        .focused($focus, equals: .search)
                        .onExitCommand { query = "" }
                        .onSubmit { focus = .sessions }
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.06)))
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                Divider()
                SessionListView(sessions: filtered, selection: $selectedID, query: normalizedQuery)
                    .focused($focus, equals: .sessions)
                    .onKeyPress(keys: [.rightArrow, .return]) { _ in
                        guard selectedID != nil else { return .ignored }
                        focus = .trail
                        return .handled
                    }
                    .overlay {
                        if store.sessions.isEmpty && store.isLoading {
                            ProgressView("Reading sessions…")
                        } else if filtered.isEmpty && !store.isLoading {
                            ContentUnavailableView.search(text: query)
                        }
                    }
            }
            .navigationSplitViewColumnWidth(min: 260, ideal: 330)
            .background {
                Button("Search") { focus = .search }
                    .keyboardShortcut("f")
                    .hidden()
            }
            .toolbar {
                ToolbarItem {
                    if store.isLoading {
                        ProgressView().controlSize(.small)
                    } else {
                        Button { store.reload() } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                            .help("Refresh (⌘R)")
                    }
                }
            }
        } detail: {
            detail
        }
        .onAppear { if selectedID == nil && !lastSessionID.isEmpty { selectedID = lastSessionID } }
        .onChange(of: selectedID) { _, id in if let id { lastSessionID = id } }
        .onChange(of: store.lastLoaded) {
            // After the first load, continue where the user left off: keyboard focus in the restored chat.
            guard !didInitialFocus else { return }
            didInitialFocus = true
            let target: Pane = store.session(id: selectedID) != nil ? .trail : .sessions
            // Wait a tick so the freshly created trail view is in the hierarchy before it takes focus.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { focus = target }
        }
    }

    @ViewBuilder
    private var detail: some View {
        if let session = store.session(id: selectedID) {
            TrailView(session: session, initialFilter: normalizedQuery, focus: $focus)
                .id(session.id)
        } else {
            ContentUnavailableView("Select a chat", systemImage: "text.bubble",
                                   description: Text("Pick a session to see its prompt trail."))
        }
    }
}

struct SessionListView: View {
    let sessions: [Session]
    @Binding var selection: String?
    let query: String

    var body: some View {
        List(sessions, selection: $selection) { s in
            SessionRow(session: s, query: query)
                .tag(s.id)
        }
    }
}

struct SessionRow: View {
    let session: Session
    let query: String

    private var matchCount: Int {
        guard !query.isEmpty else { return 0 }
        return session.turns.filter {
            $0.prompt.lowercased().contains(query) || $0.fullResponse.lowercased().contains(query)
        }.count
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            AgentBadge(agent: session.agent, size: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(session.title)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Text(session.project).lineLimit(1)
                    Text("·")
                    Text("\(session.turns.count) prompts")
                    if let source = session.source {
                        SourceTag(source: source, agent: session.agent)
                    }
                    if matchCount > 0 {
                        Text("· \(matchCount) match\(matchCount == 1 ? "" : "es")")
                            .foregroundStyle(Color.accentColor)
                    }
                    Spacer(minLength: 4)
                    Text(session.updated.formatted(.relative(presentation: .named)))
                        .lineLimit(1)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

/// Small pill naming the client a chat came from. CLI is tinted in the agent's color so it stands out.
struct SourceTag: View {
    let source: String
    let agent: Agent

    var body: some View {
        let isCLI = source == Session.cliSource
        Text(source)
            .font(.system(size: 9.5, weight: .semibold))
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .foregroundStyle(isCLI ? agent.color : Color.secondary)
            .background(RoundedRectangle(cornerRadius: 3).fill(isCLI ? agent.color.opacity(0.16) : Color.primary.opacity(0.07)))
            .fixedSize()
    }
}
