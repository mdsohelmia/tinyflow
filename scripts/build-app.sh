#!/bin/bash
# Builds build/TinyFlow.app. Usage: scripts/build-app.sh [--identity NAME]
# Without an identity the app is signed ad hoc, and macOS may ask for Accessibility again after each rebuild.
set -euo pipefail

IDENTITY=-
if [ "${1:-}" = "--identity" ]; then IDENTITY="${2:?--identity needs a name}"; fi

cd "$(dirname "$0")/.."
scripts/build-tinyasr.sh
swift build -c release --arch arm64 --product TinyFlow

APP=build/TinyFlow.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build -c release --arch arm64 --show-bin-path)/TinyFlow" "$APP/Contents/MacOS/"
cp Support/Info.plist "$APP/Contents/"
cp Support/AppIcon.icns LICENSE THIRD_PARTY_NOTICES.md "$APP/Contents/Resources/"
strip -x "$APP/Contents/MacOS/TinyFlow"
codesign --force --sign "$IDENTITY" "$APP"
echo "Built $APP"
