#!/usr/bin/env bash
# Builds build/DualSenseControl.app and signs it.
# Usage: scripts/build-app.sh [--run]
set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME="DualSenseControl"
BUNDLE_ID="local.DualSenseControl"
APP="build/$APP_NAME.app"

swift build -c release
BIN="$(swift build -c release --show-bin-path)/$APP_NAME"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN" "$APP/Contents/MacOS/$APP_NAME"
cp Resources/Info.plist "$APP/Contents/Info.plist"

# Sign with a real certificate so the Accessibility grant survives rebuilds.
# Ad hoc signatures change on every build, and macOS then silently ignores the old grant.
IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')}"
if [[ -z "$IDENTITY" ]]; then
  echo "warning: no Apple Development certificate found, signing ad hoc." >&2
  echo "         Remove and re-add the app under Accessibility after every rebuild." >&2
  IDENTITY="-"
fi
codesign --force --sign "$IDENTITY" --identifier "$BUNDLE_ID" "$APP"
codesign --verify --strict "$APP"
echo "Built $APP"

if [[ "${1:-}" == "--run" ]]; then
  pkill -x "$APP_NAME" 2>/dev/null && sleep 0.5 || true
  open "$APP"
  echo "Launched. Log: ~/Library/Logs/$APP_NAME.log"
fi
