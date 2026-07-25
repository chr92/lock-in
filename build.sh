#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"

APP_NAME="LockIn"
# Build outside the repo by default. If the checkout sits in an iCloud Drive /
# file-provider synced folder, the sync daemon re-tags the bundle with
# com.apple.FinderInfo moments after signing, which invalidates the signature
# non-deterministically. A cache directory is never synced.
BUILD_DIR="${LOCKIN_BUILD_DIR:-$HOME/Library/Caches/LockInBuild}"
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

# This repo may live in a file-provider-synced folder (iCloud Drive and
# friends), which keeps re-tagging files with extended attributes. codesign
# refuses to sign over com.apple.FinderInfo in particular, so clear attributes
# immediately before signing and retry if sync re-adds them mid-flight.
sign_bundle() {
    xattr -cr "$APP_BUNDLE" 2>/dev/null || true
    find "$APP_BUNDLE" -exec xattr -d com.apple.FinderInfo {} \; 2>/dev/null || true
    # --deep is deprecated and unnecessary for a single-executable bundle.
    codesign --force --sign - "$APP_BUNDLE" 2>/dev/null
}

signed=false
for _ in 1 2 3; do
    if sign_bundle; then signed=true; break; fi
    sleep 1
done

if [ "$signed" != true ]; then
    echo "Error: codesign failed after 3 attempts." >&2
    codesign --force --sign - "$APP_BUNDLE"   # rerun to surface the message
    exit 1
fi

# Catch a partially-written signature rather than shipping a broken bundle.
if ! codesign --verify --strict "$APP_BUNDLE" 2>/dev/null; then
    echo "Error: signature verification failed for $APP_BUNDLE" >&2
    codesign --verify --strict "$APP_BUNDLE"
    exit 1
fi

echo
echo "Built: $APP_BUNDLE ($BUILD_STAMP)"
echo "Run:   open $APP_BUNDLE"
