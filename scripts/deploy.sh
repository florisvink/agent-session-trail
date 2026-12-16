#!/usr/bin/env bash
# Deploys Agent Trail: release build → install to ~/Applications → restart the app → verify it runs.
# Usage: ./scripts/deploy.sh
set -euo pipefail

cd "$(dirname "$0")/.."
APP_NAME="Agent Trail"
INSTALLED="$HOME/Applications/${APP_NAME}.app"
PROCESS_PATTERN="${APP_NAME}.app/Contents/MacOS/AgentTrail"

./scripts/build-app.sh --install

# Quit every running copy (installed or from ./build) so the new build is what's on screen.
if pgrep -f "$PROCESS_PATTERN" >/dev/null; then
  osascript -e "tell application \"${APP_NAME}\" to quit" >/dev/null 2>&1 || true
  for _ in {1..20}; do
    pgrep -f "$PROCESS_PATTERN" >/dev/null || break
    sleep 0.25
  done
  for pid in $(pgrep -f "$PROCESS_PATTERN" || true); do kill "$pid" 2>/dev/null || true; done
fi

# Make Finder/Dock pick up a changed icon instead of a cached one.
touch "$INSTALLED"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$INSTALLED" || true

open "$INSTALLED"

for _ in {1..20}; do
  if pgrep -f "$PROCESS_PATTERN" >/dev/null; then
    VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$INSTALLED/Contents/Info.plist")
    COMMIT=$(/usr/libexec/PlistBuddy -c "Print :AgentTrailCommit" "$INSTALLED/Contents/Info.plist" 2>/dev/null || echo "?")
    echo "Deployed and running: $INSTALLED (build $VERSION, commit $COMMIT)"
    exit 0
  fi
  sleep 0.25
done

echo "Installed to $INSTALLED, but the app did not start." >&2
exit 1
