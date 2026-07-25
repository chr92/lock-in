#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"

BUILD_DIR="${LOCKIN_BUILD_DIR:-$HOME/Library/Caches/LockInBuild}"
SOURCE_APP="$BUILD_DIR/LockIn.app"

# Always rebuild so an install can't quietly ship a stale bundle.
./build.sh

DEST="/Applications/LockIn.app"

# A running instance keeps the old binary in memory, and clicking the Dock icon
# just re-activates it — so an "install" can silently appear to do nothing.
if pgrep -x LockIn >/dev/null 2>&1; then
    echo "Quitting running LockIn instance..."
    killall LockIn 2>/dev/null || true
    while pgrep -x LockIn >/dev/null 2>&1; do sleep 0.2; done
fi

# Replace any prior install. /Applications usually allows the user to write
# without sudo; if not, fall back.
if [ -d "$DEST" ]; then
    rm -rf "$DEST" 2>/dev/null || sudo rm -rf "$DEST"
fi

if cp -R "$SOURCE_APP" "$DEST" 2>/dev/null; then
    :
else
    sudo cp -R "$SOURCE_APP" "$DEST"
fi

# Strip macOS quarantine attribute so Gatekeeper doesn't complain about an
# unsigned app on first launch.
xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true

# /Applications isn't file-provider synced, so the signature should hold here
# even when the checkout itself is. Verify rather than assume.
if ! codesign --verify --strict "$DEST" 2>/dev/null; then
    echo "Warning: signature check failed at $DEST; re-signing in place." >&2
    xattr -cr "$DEST" 2>/dev/null || true
    find "$DEST" -exec xattr -d com.apple.FinderInfo {} \; 2>/dev/null || true
    codesign --force --sign - "$DEST"
    codesign --verify --strict "$DEST"
fi

echo
echo "Installed to $DEST"
echo
echo "Next steps:"
echo "  1. Open Finder → Applications → drag LockIn into the Dock."
echo "  2. First launch: macOS may say it's from an unidentified developer."
echo "     Right-click LockIn in the Dock → Open → Open in the dialog."
echo "     After that, single-click to launch normally."
