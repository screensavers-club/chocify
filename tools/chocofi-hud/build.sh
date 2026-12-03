#!/bin/bash
# Builds "Chocofi HUD.app" and installs it to ~/Applications.
set -euo pipefail
cd "$(dirname "$0")"
APP="build/Chocofi HUD.app"
rm -rf build && mkdir -p "$APP/Contents/MacOS"
swiftc -O -swift-version 5 -o "$APP/Contents/MacOS/ChocofiHUD" Sources/*.swift -framework AppKit -framework IOKit -framework ServiceManagement
cp Info.plist "$APP/Contents/Info.plist"
# Sign with a real identity when there is one, so macOS keeps the Accessibility permission across
# rebuilds (an ad-hoc signature changes every build and macOS forgets the grant).
IDENTITY=$(security find-identity -v -p codesigning | sed -nE 's/.*"(Apple Development[^"]*)".*/\1/p' | head -1)
codesign --force --sign "${IDENTITY:--}" "$APP"
mkdir -p "$HOME/Applications"
rm -rf "$HOME/Applications/Chocofi HUD.app"
cp -R "$APP" "$HOME/Applications/"
echo "installed: $HOME/Applications/Chocofi HUD.app"
