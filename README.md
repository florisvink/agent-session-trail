# Agent Trail

A native macOS app that shows the chats of all your coding agents in one window, built for **navigating long chats fast**: every turn shows your prompt (1–2 lines) and a short preview of the agent's final answer. Expand a turn only when you need the full response.

## Sources (read-only)

| Agent | Location |
|---|---|
| GitHub Copilot (CLI / app) | `~/.copilot/session-state/<id>/events.jsonl` + `workspace.yaml` |
| Claude Code | `~/.claude/projects/<project>/<session>.jsonl` |
| Hermes | `~/.hermes/state.db` and `~/.hermes/profiles/<name>/state.db` (SQLite) |

**Projects** are the chat's repo folder for Copilot and Claude (worktrees are grouped under their repo) and the profile for Hermes. Projects with the same name merge across agents (case-insensitive), so a Hermes `cloud-sync` profile and a `~/Documents/cloud-sync` repo form one project.

**Source**: each Claude and Copilot chat shows a small tag for where it was started: Claude Code **Desktop** or **CLI**, Copilot **App** or **CLI**. The sidebar lists the sources under each agent as filters.

The sidebar only lists agents that have chats on this Mac; an agent that isn't installed doesn't appear.

Files are never modified. Parsed sessions are cached by file modification time, so refreshing (⌘R, or switching back to the app) only re-reads changed chats.

## Build & deploy

Requires macOS 15+ and Xcode / Swift 6.

```sh
./scripts/deploy.sh               # build, install to ~/Applications, restart the app — use this after every change
./scripts/build-app.sh            # only build build/Agent Trail.app
./scripts/check-parsers.sh        # headless summary of what the parsers read from your data (--recent lists session ids)
./scripts/screenshot.sh [out.png] # capture the app window
```

During development `swift run` also works. The installed app is `~/Applications/Agent Trail.app`; drag it to the Dock once and it stays there across deploys.

### Install via Homebrew (e.g. managed laptops that block downloaded apps)

The repo doubles as a Homebrew tap; the formula builds the app from source on the machine itself (needs the Xcode Command Line Tools and git access to this private repo):

```sh
brew tap florisvink/agent-session-trail https://github.com/florisvink/agent-session-trail
brew install --HEAD agent-trail
agent-trail &                          # or: open "$(brew --prefix)/opt/agent-trail/Agent Trail.app"
brew upgrade --fetch-HEAD agent-trail  # update to the latest commit
```

## Keyboard

| Key | Action |
|---|---|
| ↑ ↓ / j k | previous / next prompt |
| PgUp PgDn | jump 10 prompts |
| space / return | expand or collapse the selected turn |
| g / G | first / last prompt |
| 1 / 2 | *Prompts only* / *With previews* |
| e | expand or collapse all |
| / | filter this chat (esc clears) |
| ← → | move between the session list and the chat |
| ⌘F | search all chats |
| ⌘R | refresh |

Expanded responses render Markdown: headings, (nested/numbered/task) lists, tables, quotes, rules and code blocks with a copy button (`Views/MarkdownView.swift`).

The ruler on the right has one tick per prompt: hover to peek at a prompt, click or drag to jump. Yellow ticks are filter hits, darker ticks are long responses.

## More documentation

- [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md): code map, data flow, each agent's storage format and parsing quirks, UI design decisions, performance notes, how to add another agent.
- [`AGENTS.md`](AGENTS.md) (also loaded via `CLAUDE.md`): the workflow coding agents must follow in this repo, including always deploying and presenting a new build.
- `design/`: the approved UI mockup (`mockup.html`), the Hermes-projects preview (`hermes-projects.html`), the Desktop/CLI source tags (`claude-source.html`) and the app icon concepts (`app-icon.html`).

The app icon's master artwork is `Resources/AppIcon.svg`; `scripts/build-app.sh` renders it to `AppIcon.icns` on every build.

## Logos

`Resources/logos/` holds the agents' official marks: Copilot and Claude from [Simple Icons](https://simpleicons.org) (CC0 SVG data), Hermes from the Hermes Agent repository's `assets/icon-master*.svg`. The logos are trademarks of their owners and are used only to identify each agent.
