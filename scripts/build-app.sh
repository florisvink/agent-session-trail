#!/usr/bin/env bash
# Builds Agent Trail.app into ./build. Pass --install to copy it to ~/Applications.
set -euo pipefail

cd "$(dirname "$0")/.."
APP_NAME="Agent Trail"
BUNDLE="build/${APP_NAME}.app"

# SWIFT_BUILD_FLAGS lets the Homebrew formula pass --disable-sandbox (brew already sandboxes builds).
read -r -a EXTRA_FLAGS <<< "${SWIFT_BUILD_FLAGS:-}"
swift build -c release --product AgentTrail ${EXTRA_FLAGS[@]+"${EXTRA_FLAGS[@]}"}
BIN="$(swift build -c release --show-bin-path ${EXTRA_FLAGS[@]+"${EXTRA_FLAGS[@]}"})/AgentTrail"

rm -rf "$BUNDLE"
mkdir -p "$BUNDLE/Contents/MacOS" "$BUNDLE/Contents/Resources"
cp "$BIN" "$BUNDLE/Contents/MacOS/AgentTrail"
cp Resources/logos/*.svg "$BUNDLE/Contents/Resources/"
./scripts/make-icon.sh "$BUNDLE/Contents/Resources/AppIcon.icns" >/dev/null

# Build number = commit count, so each deployed build maps to a commit.
BUILD_NUMBER=$(git rev-list --count HEAD 2>/dev/null || echo 1)
COMMIT=$(git rev-parse --short HEAD 2>/dev/null || echo unknown)
[[ -n "$(git status --porcelain 2>/dev/null)" ]] && COMMIT="${COMMIT}+dirty"

cat > "$BUNDLE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>${APP_NAME}</string>
  <key>CFBundleDisplayName</key><string>${APP_NAME}</string>
  <key>CFBundleIdentifier</key><string>com.florisvink.agenttrail</string>
  <key>CFBundleExecutable</key><string>AgentTrail</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>CFBundleVersion</key><string>${BUILD_NUMBER}</string>
  <key>AgentTrailCommit</key><string>${COMMIT}</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

codesign --force --sign - "$BUNDLE" >/dev/null
echo "Built $BUNDLE"

if [[ "${1:-}" == "--install" ]]; then
  mkdir -p "$HOME/Applications"
  rm -rf "$HOME/Applications/${APP_NAME}.app"
  cp -R "$BUNDLE" "$HOME/Applications/"
  echo "Installed to ~/Applications/${APP_NAME}.app"
fi
