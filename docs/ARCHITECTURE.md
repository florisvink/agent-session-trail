# Architecture & knowledge base

Everything needed to continue work on Agent Trail without the original chat: how the code is organized, how each agent stores its chats (including the quirks the parsers work around), and the design decisions made with the user.

## Code map

```
Package.swift                     SwiftPM executable "AgentTrail", macOS 15, Swift 5 mode, links sqlite3
Sources/AgentTrail/
  AgentTrailApp.swift             @main App, ⌘R command, AppDelegate (activation policy for `swift run`)
  Models.swift                    Agent, Session, Turn, TextUtil (one-line + preview helpers)
  SessionStore.swift              ParseCache (mtime+size), Loader (parallel parse), SessionStore (ObservableObject)
  Sources/
    Parsing.swift                 JSONL line iteration (mmap + memchr/memmem prefilter), ISO dates, regex helpers
    CopilotSource.swift           GitHub Copilot parser
    ClaudeSource.swift            Claude Code parser (+ prompt cleaning)
    HermesSource.swift            Hermes parser (SQLite, profiles, schema fallbacks)
  Views/
    ContentView.swift             3-column NavigationSplitView: sidebar (agents, projects), session list + search, detail
    TrailView.swift               The chat "trail": header, turn rows, keyboard handling, ruler/minimap, footer
    MarkdownView.swift            Block Markdown parser + renderer (tables, lists, code, quotes, headings)
    AgentLogo.swift               Official logos (SVG via NSImage) → AgentBadge
Resources/logos/                  copilot.svg, claude.svg (Simple Icons), hermes.svg / hermes-dark.svg (Hermes repo)
Resources/AppIcon.svg             App icon master artwork (rendered to AppIcon.icns at build time)
scripts/
  build-app.sh                    Release build → build/Agent Trail.app (Info.plist, logos, icon, ad-hoc codesign); --install;
                                  extra `swift build` flags via SWIFT_BUILD_FLAGS (brew passes --disable-sandbox)
  make-icon.sh                    Renders Resources/AppIcon.svg → .icns (all sizes) via NSImage + iconutil
  deploy.sh                       build-app --install, quit running copies, refresh icon cache, relaunch, verify
  check-parsers.sh                Headless parser summary against real data (scripts/parser-check/main.swift)
  screenshot.sh                   Capture the app window to a PNG
Formula/agent-trail.rb            Homebrew formula (HEAD-only; the repo is its own tap). For managed Macs that ignore
                                  unsigned downloaded apps: brew builds from source locally, so no quarantine flag.
                                  Installs the .app in the keg plus a `agent-trail` launcher that execs the binary.
design/
  mockup.html                     Approved UI mockup (clickable)
  hermes-projects.html            Preview used to decide how Hermes profiles become projects
  app-icon.html                   The four app icon concepts (user chose #2, "one pane of glass")
  claude-source.html              Mockup of the Desktop/CLI source tags and sidebar filters
```

Bundle id: `com.florisvink.agenttrail`. `CFBundleVersion` = git commit count; Info.plist key `AgentTrailCommit` = short hash (`+dirty` if built with uncommitted changes), so a running build can be traced to a commit. Preferences (`UserDefaults`): `promptsOnly`, `previewLines`, `lastSessionID`.

## Data flow

1. `SessionStore.reload()` runs on launch, on ⌘R, and whenever the app becomes active.
2. `Loader.loadAll` lists every source file/db, stamps it (modification date + size; for SQLite also the `-wal` file) and parses only changed ones, in parallel (`DispatchQueue.concurrentPerform`). A full cold load of ~1.3 GB of logs takes ~1.5 s; a warm reload takes a few ms.
3. Each parser returns `Session`s; `Session.finalize()` sets a fallback title (first prompt), precomputes `Turn.responseSize` and builds a lowercase `searchBlob` (title, folder, project, prompts, responses) for global search.
4. Views filter in memory. Turn ids equal their index in `session.turns` (the ruler relies on this).

### Session / Turn model

- A **Turn** = one real user prompt + all assistant text messages until the next prompt (`responses`), plus a tool-call count.
- Collapsed rows show the **final** assistant message (`finalResponse`); earlier ones are usually narration ("let me check…"). Expanded rows show all, earlier ones dimmed.
- Assistant output before the first prompt goes into a synthetic turn "(session start)".

### Projects

`Session.project` = Hermes profile, else derived from the working folder: the last path component, except worktrees — `…/<repo>/.claude/worktrees/<name>` and `…/copilot-worktrees/<repo>/<name>` map to `<repo>`. Grouping uses `projectKey` (lowercased), so same-named projects **merge across agents** (decision: user chose this; e.g. Hermes profile `cloud-sync` + `~/Documents/cloud-sync`). The sidebar shows the most common spelling and the agents used, most-used first.

## Agent data formats & quirks

### GitHub Copilot — `~/.copilot/session-state/<id>/`

- `workspace.yaml`: flat `key: value` (`name` = title, `cwd`, `created_at`, `updated_at`, `client_name`). Parsed by hand; no YAML lib.
- `client_name` names the host that ran the Copilot runtime → `Session.source`: `github/autopilot` = the GitHub Copilot app (**App**); empty/missing or containing `cli` = **CLI**; `vscode` = **VS Code**; anything else is shown as-is. As of Dec 2026 all local sessions are `github/autopilot`; the exact value the standalone CLI writes is unverified (no CLI sessions on this machine).
- `events.jsonl`: one event per line, each starting with `{"type":"…"`, so the type can be matched as a byte prefix before decoding JSON. Used: `user.message` (`data.content`), `assistant.message` (`data.content`, `data.toolRequests`), `session.start` (`data.context.cwd`, fallback).
- `assistant.message` with `data.parentToolCallId` is **sub-agent output** → skipped.
- Many session dirs have no `events.jsonl` (empty/aborted sessions) → skipped. Files can be 20+ MB (base64 binary assets), hence the prefix filter.

### Claude Code — `~/.claude/projects/<encoded-path>/<session>.jsonl`

- Only top-level `*.jsonl` per project dir; subdirectories hold sub-agent data and are ignored. Lines with `isSidechain: true` are sub-agent turns → skipped.
- Relevant line types: `user`, `assistant`, `custom-title` (`customTitle`, preferred), `ai-title` (`aiTitle`). Many other types (`api-request`, `file-history-*`, …) are skipped by a substring prefilter before JSON decoding.
- Assistant messages are streamed as several lines sharing `message.id`, each with one content block; `text` blocks are collected, `tool_use` blocks counted.
- A `user` line is a real prompt only if: not `isMeta`, `origin.kind` is absent or `human` (skips `task-notification`, `peer`), and it isn't a `tool_result`. Then `ClaudeSource.clean`:
  - drops interrupts (`[Request interrupted`), compaction summaries (`This session is being continued`), local command output (`<local-command-…`, `<bash-stdout>`), `Caveat:` meta;
  - strips `<system-reminder>…</system-reminder>` and `<artifact-view-context …>…</artifact-view-context>` (Claude desktop's hidden context before the user's text);
  - rewrites `<command-name>/x</command-name><command-args>…` → `/x …`, `<bash-input>cmd</bash-input>` → `$ cmd`; removes `<pasted_content>` tags;
  - for lines without `origin`, anything still starting with `<` is treated as injected.
- `cwd` comes from user lines; worktree sessions have `cwd` inside `.claude/worktrees/`.
- `entrypoint` (on user/assistant lines) says where the chat was started → `Session.source`: `claude-desktop` = **Desktop** (Claude Code inside the Claude desktop app), `cli` = **CLI**, `claude-vscode` = VS Code, `sdk-*` = SDK. The first value wins; transcripts without the field predate it and are CLI.

### Hermes — `~/.hermes/state.db` + `~/.hermes/profiles/<profile>/state.db`

- SQLite (WAL). Opened read-only with a busy timeout; the `-wal` file is part of the cache stamp.
- `sessions`: `title`/`display_name`, `cwd` (always the home folder in practice), `started_at`/`last_activity_at` (unix seconds). Rows with `parent_session_id` or `source = 'subagent'` are delegated sub-agents → skipped (none exist yet; if they appear, nest them under the parent chat rather than making them projects).
- `messages`: roles `user`/`assistant`/`tool`; tool messages are ignored, `tool_calls` (JSON array) counted. Uses `active = 1 OR compacted = 1` and `_compressed_summary = 0` to show the full history without compaction summaries; falls back to a simpler query for older schemas without those columns (same for `sessions`).
- User messages starting with `[IMPORTANT:` that mention "background process" are system notifications → skipped (`[IMPORTANT: Background process … completed` and the batched `[IMPORTANT: 3 background process results arrived …`).
- Each profile is the session's project (main db → no profile → folder-based, i.e. the home folder name). `~/.hermes/projects.db` exists but is unused by the user.
- Session ids: `hermes:<profile|default>:<id>`.

### Not yet supported

`~/.codex/sessions` (Codex CLI) doesn't exist on this machine. To add an agent: new `Agent` case (name, color, symbol fallback, logo in `AgentLogo.swift` + `Resources/logos/`), a parser in `Sources/AgentTrail/Sources/`, register in `Loader.loadAll`, document its quirks here.

## UI design decisions (agreed with the user)

- Three columns: sidebar (agents with counts — only agents that have chats on this Mac, so an agent that isn't installed doesn't appear; projects with agent logos and counts) → session list (search on top, newest first) → trail.
- Source of a chat (Claude: Desktop/CLI, Copilot: App/CLI): a small tag on every session row and in the chat header (`SourceTag`; CLI tinted in the agent color, others gray), plus sub-filters under an agent in the sidebar (`SidebarItem.source`) — always, even when all of an agent's chats come from one source (user asked for this: on a Mac with only Claude CLI chats, "CLI" should still be listed). Approved in `design/claude-source.html`.
- Trail row: number + time gutter; **your prompt** in a light-blue rounded block with a small blue capsule marker (no "JIJ"/"You" text — user asked to remove it); the **agent's reply** below with the agent's logo and a thin line in the agent's color. Selected turn: light gray background + accent bar.
- Modes: *Prompts only* (one line per prompt — a table of contents) and *With previews* (prompt ≤ 2 lines + response N lines, adjustable 1–12). Click a selected row or press space to expand.
- Ruler/minimap on the right: one tick per prompt, hover peeks the prompt, click/drag jumps; yellow = filter hit, darker = long response; outline = visible range. The tooltip is drawn as an overlay on the trail container (inside the ruler it was hidden behind the AppKit-backed ScrollView).
- App icon: "one pane of glass" — chat bubbles in the three agent colors behind one glass pane carrying the app's prompt-trail motif (blue markers + lines). Deliberately does not use the agents' official logos (third-party trademarks). Follows the macOS grid (824 px tile on a 1024 px canvas, own soft shadow). Edit `Resources/AppIcon.svg`; avoid SVG filters/`<use>` since NSImage's SVG renderer may not support them.
- Official logos: Copilot monochrome (label color), Claude spark in #D97757, Hermes app icon (dark variant in dark mode).
- Markdown: collapsed previews use inline Markdown with headings/quotes stripped and tables flattened to "a · b · c"; expanded responses use `MarkdownView` (block level). Expanded text is capped at 40k characters with a "Show everything" button.
- Global search pre-fills the in-chat filter when the opened chat has matches.

## Performance notes

- Never JSON-decode every line: byte-prefix / `memmem` filters skip >90 % of lines.
- `Turn.responseSize` is precomputed; strings from `JSONSerialization` are bridged, so `count`/`utf8.count` on them in hot paths (ruler drawing) was too slow.
- Collapsed previews are capped (`TextUtil.preview`, ~1200 chars) so SwiftUI never lays out megabytes of text; `MDCache` caches parsed Markdown blocks.
