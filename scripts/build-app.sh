#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-or-later
# Build DSLRCam.app (menu-bar controller) with swiftc alone, so the Command Line Tools are enough (no Xcode).
# The Xcode project (project.yml) builds the same sources plus tests and the option-A camera extension.
# Usage: scripts/build-app.sh [--install]   (--install copies it to /Applications)
set -euo pipefail
ROOT=${0:A:h:h}
source "$ROOT/scripts/toolchain.sh"
APP=$ROOT/build/app/DSLRCam.app
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
xcrun swiftc -O -swift-version 6 -parse-as-library -target arm64-apple-macos14.0 -module-name DSLRCam \
  "$ROOT/App/DSLRCamApp.swift" "$ROOT/App/ControlClient.swift" "$ROOT/App/AutoStart.swift" \
  -o "$APP/Contents/MacOS/DSLRCam"
cat >"$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>dev.wk.DSLRCam</string>
  <key>CFBundleName</key><string>DSLRCam</string>
  <key>CFBundleExecutable</key><string>DSLRCam</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
PLIST
cp -R "$ROOT/LICENSE" "$ROOT/LICENSES" "$ROOT/THIRD_PARTY_NOTICES.md" "$APP/Contents/Resources/"
codesign --force -s - "$APP"  # ad-hoc: no Apple developer account needed
echo "built $APP"
if [[ ${1:-} == --install ]]; then
  pkill -x DSLRCam 2>/dev/null || true
  rm -rf /Applications/DSLRCam.app && cp -R "$APP" /Applications/
  echo "installed /Applications/DSLRCam.app"
fi
