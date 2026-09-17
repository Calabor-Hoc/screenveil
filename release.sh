#!/bin/bash

# ScreenVeil local release packager.
#
# This script intentionally performs no Git or GitHub mutations. It builds a
# Apple Silicon app, creates reviewable ZIP/DMG artifacts, and writes checksums.
# Public distribution should additionally use Developer ID signing and Apple
# notarization.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR"

APP_NAME="ScreenVeil"
BUILD_VERSION=$(sed -n 's/^VERSION="\([^"]*\)"/\1/p' build.sh)
VERSION="${1:-$BUILD_VERSION}"

if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+([.-][A-Za-z0-9.-]+)?$ ]]; then
    echo "Error: version must look like 1.0.0 or 1.0.0-rc.1"
    exit 1
fi

if [ "$VERSION" != "$BUILD_VERSION" ]; then
    echo "Error: requested version $VERSION does not match build.sh VERSION=$BUILD_VERSION"
    exit 1
fi

if ! command -v hdiutil >/dev/null 2>&1; then
    echo "Error: hdiutil is required to create the DMG."
    exit 1
fi

DIST_DIR="$SCRIPT_DIR/dist/$VERSION"
APP_BUNDLE="$SCRIPT_DIR/build/$APP_NAME.app"
ZIP_PATH="$DIST_DIR/$APP_NAME-v$VERSION.zip"
DMG_PATH="$DIST_DIR/$APP_NAME-v$VERSION.dmg"
CHECKSUM_PATH="$DIST_DIR/SHA256SUMS.txt"
STAGING_DIR="$SCRIPT_DIR/build/dmg-root"
RELEASE_SOURCE_DIR=$(mktemp -d /tmp/screenveil-release.XXXXXX)

cleanup_release_source() {
    rm -rf "$RELEASE_SOURCE_DIR"
}
trap cleanup_release_source EXIT

echo "Building Apple Silicon $APP_NAME $VERSION..."
cp "$SCRIPT_DIR/Package.swift" "$SCRIPT_DIR/build.sh" "$RELEASE_SOURCE_DIR/"
if [ -f "$SCRIPT_DIR/Package.resolved" ]; then
    cp "$SCRIPT_DIR/Package.resolved" "$RELEASE_SOURCE_DIR/"
fi
cp -R "$SCRIPT_DIR/Sources" "$SCRIPT_DIR/AppIcon.icon" "$RELEASE_SOURCE_DIR/"
if [ -f "$SCRIPT_DIR/AppIcon.icns" ]; then
    cp "$SCRIPT_DIR/AppIcon.icns" "$RELEASE_SOURCE_DIR/"
fi

SCREENVEIL_DISABLE_SWIFTPM_SANDBOX=1 "$RELEASE_SOURCE_DIR/build.sh"

rm -rf "$SCRIPT_DIR/build"
mkdir -p "$SCRIPT_DIR/build"
ditto "$RELEASE_SOURCE_DIR/build/$APP_NAME.app" "$APP_BUNDLE"

test -d "$APP_BUNDLE"
# SwiftPM can reuse dependency objects that contain the original checkout path
# in diagnostic strings. Replace only that path with an equal-length neutral
# prefix before signing; this preserves the Mach-O layout and symbol offsets.
python3 - "$APP_BUNDLE/Contents/MacOS/$APP_NAME" "$SCRIPT_DIR" <<'PY'
from pathlib import Path
import sys

binary_path = Path(sys.argv[1])
original = sys.argv[2].encode()
neutral = b"/ScreenVeil/source" + b"_" * (len(original) - len(b"/ScreenVeil/source"))
if len(neutral) != len(original):
    raise SystemExit("Cannot redact source path without changing binary size")
binary = binary_path.read_bytes()
binary_path.write_bytes(binary.replace(original, neutral))
PY
codesign --force --deep --sign - "$APP_BUNDLE"
if strings "$APP_BUNDLE/Contents/MacOS/$APP_NAME" | grep -E '/Users/|/var/folders/' >/dev/null; then
    echo "Error: release binary contains a personal filesystem path."
    exit 1
fi
codesign --verify --deep --strict "$APP_BUNDLE"

rm -rf "$DIST_DIR" "$STAGING_DIR"
mkdir -p "$DIST_DIR" "$STAGING_DIR"
cp "$SCRIPT_DIR/RELEASE_NOTES.md" "$DIST_DIR/RELEASE_NOTES.md"

echo "Creating ZIP..."
ditto -c -k --keepParent "$APP_BUNDLE" "$ZIP_PATH"

echo "Creating DMG..."
ditto "$APP_BUNDLE" "$STAGING_DIR/$APP_NAME.app"
ln -s /Applications "$STAGING_DIR/Applications"
hdiutil create \
    -volname "$APP_NAME" \
    -srcfolder "$STAGING_DIR" \
    -ov \
    -format UDZO \
    "$DMG_PATH"

rm -rf "$STAGING_DIR"

echo "Verifying archives..."
ditto -x -k "$ZIP_PATH" "$SCRIPT_DIR/build/zip-verify"
codesign --verify --deep --strict "$SCRIPT_DIR/build/zip-verify/$APP_NAME.app"
rm -rf "$SCRIPT_DIR/build/zip-verify"
hdiutil verify "$DMG_PATH"

(
    cd "$DIST_DIR"
    shasum -a 256 "$(basename "$ZIP_PATH")" "$(basename "$DMG_PATH")" > "$(basename "$CHECKSUM_PATH")"
)

cat > "$DIST_DIR/RELEASE-INFO.txt" << EOF
$APP_NAME $VERSION

Bundle ID: com.jzymessi.screenveil
Architectures: $(lipo -archs "$APP_BUNDLE/Contents/MacOS/$APP_NAME")
Minimum macOS: $(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$APP_BUNDLE/Contents/Info.plist")
Signature: ad-hoc local review build
Notarized: no

This package was prepared locally. No Git tag, push, GitHub repository, or
GitHub Release was created by release.sh.
EOF

echo
echo "Local release prepared:"
ls -lh "$ZIP_PATH" "$DMG_PATH" "$CHECKSUM_PATH" "$DIST_DIR/RELEASE-INFO.txt" "$DIST_DIR/RELEASE_NOTES.md"
echo
echo "Nothing was uploaded."
