#!/usr/bin/env bash
# Captures the Agent Trail window to a PNG (default /tmp/agent-trail.png), for verifying UI changes.
# Usage: ./scripts/screenshot.sh [output.png]
set -euo pipefail

OUT="${1:-/tmp/agent-trail.png}"
WINDOW_ID=$(swift - <<'EOF'
import CoreGraphics
let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
for w in windows where ["AgentTrail", "Agent Trail"].contains(w["kCGWindowOwnerName"] as? String ?? "") {
    if let b = w["kCGWindowBounds"] as? [String: Any], (b["Height"] as? Double ?? 0) > 200 {
        print(w["kCGWindowNumber"]!)
        break
    }
}
EOF
)

if [[ -z "$WINDOW_ID" ]]; then
  echo "Agent Trail window not found; is the app running? (./scripts/deploy.sh)" >&2
  exit 1
fi

screencapture -o -x -l "$WINDOW_ID" "$OUT"
echo "$OUT"
