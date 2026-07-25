#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"

APP_NAME="LockIn"
BUILD_DIR="build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
EXEC_DIR="$APP_BUNDLE/Contents/MacOS"
RES_DIR="$APP_BUNDLE/Contents/Resources"

if [ ! -f "Resources/AppIcon.icns" ]; then
    echo "Error: Resources/AppIcon.icns is missing — it should be checked into the repo." >&2
    exit 1
fi

rm -rf "$APP_BUNDLE"
mkdir -p "$EXEC_DIR" "$RES_DIR"
cp Info.plist "$APP_BUNDLE/Contents/Info.plist"
cp Resources/AppIcon.icns "$RES_DIR/AppIcon.icns"

# Stamp a build timestamp into the bundle (not the source plist) so the running
# app can report exactly which build it is — shown in the timer popover.
BUILD_STAMP="$(date +%Y%m%d-%H%M%S)"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_STAMP" \
    "$APP_BUNDLE/Contents/Info.plist"

# arm64-only, optimized release. -whole-module-optimization lets the
# compiler inline across files and produces a smaller, faster binary.
swiftc -O -whole-module-optimization \
    -target arm64-apple-macos13 \
    -framework Cocoa -framework SwiftUI -framework WebKit \
    Sources/main.swift Sources/AppDelegate.swift Sources/EntryView.swift Sources/LockedWindowController.swift \
    -o "$EXEC_DIR/$APP_NAME"

# Strip extended attributes that codesign refuses to sign over.
xattr -cr "$APP_BUNDLE"

# Ad-hoc sign so macOS lets us run an unsigned bundle from Finder.
codesign --force --deep --sign - "$APP_BUNDLE"

echo
echo "Built: $APP_BUNDLE"
echo "Run:   open $APP_BUNDLE"
