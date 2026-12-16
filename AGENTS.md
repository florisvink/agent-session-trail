# Agent instructions — Agent Trail

Agent Trail is a native macOS SwiftUI app (Swift Package, no Xcode project) that shows the chats of the user's AI agents (GitHub Copilot, Claude Code, Hermes) in one window, optimized for navigating long chats quickly. Read `README.md` for features and `docs/ARCHITECTURE.md` for the code map, data formats and past design decisions before changing anything.

## Required workflow for every change

The user expects to be **presented with a new, running build after every change or feature**. Do not stop at "it compiles".

1. Make the change.
2. If parsing/data logic changed: `./scripts/check-parsers.sh` — check the counts look sane and "Prompts that look injected" stays 0.
3. Deploy: `./scripts/deploy.sh` — release build, installs to `~/Applications/Agent Trail.app`, quits any running copy, relaunches, verifies it runs.
4. Verify visually for UI changes: `./scripts/screenshot.sh /tmp/agent-trail.png`, then view the image. See "Driving the UI" below.
5. Update `README.md` (user-facing behavior, shortcuts) and `docs/ARCHITECTURE.md` (code, data quirks, decisions) in the same change.
6. Commit to git (`main`) with a descriptive message, so every deployed build has a matching commit.
7. Tell the user briefly what changed and that the new build is installed and running.

For larger UI changes, the user prefers to **see a design first**: make a clickable HTML mockup in `design/` (use real data where possible), open it, and get approval before building it in SwiftUI.

## Conventions

- Swift 6 toolchain in Swift 5 language mode (`Package.swift`), minimum macOS 15. macOS 15 APIs (e.g. `onScrollTargetVisibilityChange`) are fine.
- Agent data is **read-only**: never write to `~/.copilot`, `~/.claude` or `~/.hermes`. SQLite is opened with `SQLITE_OPEN_READONLY`.
- One parser per agent in `Sources/AgentTrail/Sources/`, each producing `[Session]` with one `Turn` per *real user prompt*. Injected system content (reminders, notifications, hidden context) must not become a prompt.
- Keep previews cheap: never lay out full responses in collapsed rows (`TextUtil.preview` caps them).
- UI text is English. The user writes in Dutch or English; answer in the language they use.
- Logos in `Resources/logos/` are copied into the bundle by `scripts/build-app.sh`; new resources must be added there too.

## Driving the UI (for verification)

- Open a specific chat at launch: `defaults write com.florisvink.agenttrail lastSessionID "<session id>"` before deploying/launching. Get ids from `./scripts/check-parsers.sh --recent` (format `claude:<uuid>`, `copilot:<uuid>`, `hermes:<profile|default>:<id>`).
- Keystrokes via AppleScript work, but activate first or they're lost:
  `osascript -e 'tell application "Agent Trail" to activate' -e 'delay 1' -e 'tell application "System Events" to set frontmost of process "AgentTrail" to true' -e 'delay 0.5' -e 'tell application "System Events" to keystroke " "'`
- `ImageRenderer` (offscreen) does not render `ScrollView` contents (code blocks look empty); verify those in the real app.
- Stop the app with `kill <pid>` (`pgrep -f "Agent Trail.app/Contents/MacOS/AgentTrail"`), or just re-run `deploy.sh`.
