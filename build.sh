#!/bin/bash

# ScreenVeil Build Script
# Compiles the app and creates the app bundle
#
# Usage:
#   ./build.sh              # Build with private APIs (GitHub release)
#   ./build.sh --appstore   # Build for App Store (no private APIs)
#   ./build.sh --release    # Build with private APIs and create a ZIP archive
#   ./build.sh --dev        # Fast iteration: debug config, Apple Silicon only
#   ./build.sh --with-updater # Enable Sparkle (requires SPARKLE_PUBLIC_ED_KEY)

set -e

# Configuration
# User-facing name and id. Must stay distinct from upstream ScreenVeil
# (com.jzymessi.screenveil) so both apps can be installed without sharing settings.
APP_NAME="DeskShade"
BUNDLE_ID="com.calaborhoc.deskshade"
VERSION="1.0.0"
BUILD_NUMBER="1"
MIN_MACOS="13.0"

# Auto-update remains disabled until ScreenVeil has its own Sparkle EdDSA key.
# Enable it explicitly with --with-updater and provide both values below as
# environment variables. This prevents builds from trusting an unrelated feed/key.
SPARKLE_FEED_URL="${SPARKLE_FEED_URL:-https://raw.githubusercontent.com/jzymessi/screenveil/main/appcast.xml}"
SPARKLE_PUBLIC_ED_KEY="${SPARKLE_PUBLIC_ED_KEY:-}"

# Check for App Store build flag
APP_STORE_BUILD=false
DEV_BUILD=false
UPDATER_ENABLED=false
BUILD_CONFIG="release"
if [[ "$*" == *"--appstore"* ]]; then
    APP_STORE_BUILD=true
    # -dead_strip_dylibs removes the Sparkle load command (all Sparkle code is
    # compiled out via APP_STORE, so nothing references it)
    SWIFT_BUILD_FLAGS=(-Xswiftc -D -Xswiftc APP_STORE -Xlinker -dead_strip_dylibs)
    echo "Building for App Store (no private APIs)..."
else
    SWIFT_BUILD_FLAGS=(-Xswiftc -D -Xswiftc NO_UPDATER -Xlinker -dead_strip_dylibs)
    if [[ "$*" == *"--with-updater"* ]]; then
        if [ -z "$SPARKLE_PUBLIC_ED_KEY" ]; then
            echo "Error: --with-updater requires SPARKLE_PUBLIC_ED_KEY."
            exit 1
        fi
        UPDATER_ENABLED=true
        SWIFT_BUILD_FLAGS=(-Xlinker -rpath -Xlinker @executable_path/../Frameworks)
    fi
fi
if [[ "$*" == *"--dev"* ]]; then
    DEV_BUILD=true
    BUILD_CONFIG="debug"
    # The outer Codex workspace already isolates this local build. SwiftPM's
    # nested sandbox cannot start there, so disable only that nested layer for
    # development builds.
    SWIFT_BUILD_FLAGS+=(--disable-sandbox -Xswiftc -D -Xswiftc PRIVACY_DEV)
    echo "Dev build: debug config, host arch only..."
fi
if [ "${SCREENVEIL_DISABLE_SWIFTPM_SANDBOX:-0}" = "1" ]; then
    SWIFT_BUILD_FLAGS+=(--disable-sandbox)
fi

# Directories
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="$SCRIPT_DIR/build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
CONTENTS="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RESOURCES_DIR="$CONTENTS/Resources"

# Release builds do not need compiler debug information. The release packager
# additionally builds from a neutral temporary path so runtime diagnostics do
# not contain the developer's checkout path.
if [ "$BUILD_CONFIG" = "release" ]; then
    SWIFT_BUILD_FLAGS+=(-Xswiftc -gnone)
fi

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

echo -e "${GREEN}Building $APP_NAME v$VERSION${NC}"
echo ""

# Clean previous build
if [ -d "$BUILD_DIR" ]; then
    echo "Cleaning previous build..."
    rm -rf "$BUILD_DIR"
fi

# Create directory structure
echo "Creating app bundle structure..."
mkdir -p "$MACOS_DIR"
mkdir -p "$RESOURCES_DIR"

# Compile Swift code
echo "Compiling Swift sources with SwiftPM..."
echo "Building $BUILD_CONFIG binary (Apple Silicon arm64 only)..."

# Get all Swift source files
SOURCES_DIR="$SCRIPT_DIR/Sources"
SWIFT_FILES=$(find "$SOURCES_DIR" -name "*.swift" -type f | sort)

echo "Source files:"
for f in $SWIFT_FILES; do
    echo "  - $(basename "$f")"
done
echo ""

swift build -c "$BUILD_CONFIG" --arch arm64 --product ScreenVeil "${SWIFT_BUILD_FLAGS[@]}"
# Ask SwiftPM for the product directory because recent Xcode versions use
# `.build/out/Products/Release` instead of the older triple-based path.
BIN_DIR=$(swift build -c "$BUILD_CONFIG" --arch arm64 --show-bin-path)
BINARY="$BIN_DIR/ScreenVeil"
if [ ! -f "$BINARY" ]; then
    echo -e "${RED}Error: Expected arm64 SwiftPM binary not found at $BINARY${NC}"
    exit 1
fi
cp "$BINARY" "$MACOS_DIR/$APP_NAME"
if [ "$(lipo -archs "$MACOS_DIR/$APP_NAME")" != "arm64" ]; then
    echo -e "${RED}Error: build produced a non-arm64 executable.${NC}"
    exit 1
fi

# Embed Sparkle.framework (direct-distribution builds only)
if [ "$APP_STORE_BUILD" = false ] && [ "$UPDATER_ENABLED" = true ]; then
    SPARKLE_FRAMEWORK=$(find "$SCRIPT_DIR/.build/artifacts/sparkle" -type d -name Sparkle.framework -print -quit)
    if [ ! -d "$SPARKLE_FRAMEWORK" ]; then
        echo -e "${RED}Error: Sparkle.framework not found at $SPARKLE_FRAMEWORK${NC}"
        echo "Run 'swift package resolve' to fetch it."
        exit 1
    fi
    echo "Embedding Sparkle.framework..."
    mkdir -p "$CONTENTS/Frameworks"
    # ditto preserves the framework's internal symlinks (required for a valid
    # code signature)
    ditto "$SPARKLE_FRAMEWORK" "$CONTENTS/Frameworks/Sparkle.framework"
fi

# Create Info.plist
echo "Creating Info.plist..."
cat > "$CONTENTS/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>$APP_NAME</string>
    <key>CFBundleIdentifier</key>
    <string>$BUNDLE_ID</string>
    <key>CFBundleName</key>
    <string>$APP_NAME</string>
    <key>CFBundleDisplayName</key>
    <string>$APP_NAME</string>
    <key>CFBundleVersion</key>
    <string>$BUILD_NUMBER</string>
    <key>CFBundleShortVersionString</key>
    <string>$VERSION</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>ITSAppUsesNonExemptEncryption</key>
    <false/>
    <key>LSMinimumSystemVersion</key>
    <string>$MIN_MACOS</string>
    <key>LSUIElement</key>
    <true/>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.healthcare-fitness</string>
    <key>NSCameraUsageDescription</key>
    <string>DeskShade uses on-device face detection to hide the screen when you look away. Camera frames are not stored or sent anywhere.</string>
    <key>NSMotionUsageDescription</key>
    <string>DeskShade uses AirPods head motion to hide the screen when you look up or turn away.</string>
    <key>NSBluetoothAlwaysUsageDescription</key>
    <string>DeskShade uses Bluetooth to detect paired AirPods for head motion tracking.</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIconName</key>
    <string>AppIcon</string>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>en</string>
        <string>es</string>
        <string>fr</string>
        <string>de</string>
        <string>ja</string>
        <string>zh-Hans</string>
    </array>
</dict>
</plist>
EOF

# Sparkle update feed keys are included only in explicitly updater-enabled
# direct-distribution builds.
if [ "$APP_STORE_BUILD" = false ] && [ "$UPDATER_ENABLED" = true ]; then
    /usr/libexec/PlistBuddy \
        -c "Add :SUFeedURL string $SPARKLE_FEED_URL" \
        -c "Add :SUPublicEDKey string $SPARKLE_PUBLIC_ED_KEY" \
        "$CONTENTS/Info.plist"
fi

# Compile app icon
# Priority: .icon file (Icon Composer) > .icns file > .iconset folder
if [ -f "$SCRIPT_DIR/AppIcon.icon/icon.json" ]; then
    echo "Compiling Icon Composer icon..."
    if ! xcrun actool "$SCRIPT_DIR/AppIcon.icon" \
        --compile "$RESOURCES_DIR" \
        --app-icon AppIcon \
        --platform macosx \
        --minimum-deployment-target 13.0 \
        --include-all-app-icons \
        --output-partial-info-plist /dev/null \
        --output-format human-readable-text > /dev/null 2>&1; then
        INSTALLED_ASSETS="/Applications/ScreenVeil.app/Contents/Resources/Assets.car"
        if [ -f "$INSTALLED_ASSETS" ]; then
            echo "Icon service unavailable. Not copying the installed ScreenVeil icon."
            echo -e "${YELLOW}Warning: app icon was not compiled. The menu bar icon is still DeskShade's shade glyph.${NC}"
        else
            echo -e "${RED}Error: Failed to compile the ScreenVeil app icon.${NC}"
            exit 1
        fi
    fi
elif [ -f "$SCRIPT_DIR/AppIcon.icns" ]; then
    echo "Copying app icon..."
    cp "$SCRIPT_DIR/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"
else
    echo -e "${YELLOW}Warning: No app icon found. The app will use default icon.${NC}"
fi

# Copy localization resources
if [ -d "$SOURCES_DIR/Resources" ]; then
    echo "Copying localization resources..."
    for lproj in "$SOURCES_DIR/Resources"/*.lproj; do
        if [ -d "$lproj" ]; then
            cp -r "$lproj" "$RESOURCES_DIR/"
        fi
    done
fi

# Embed provisioning profile for App Store builds
if [ "$APP_STORE_BUILD" = true ]; then
    PROFILE_PATH="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles/eb353b46-54c5-48f3-ac94-8f7ba507c43f.provisionprofile"
    if [ -f "$PROFILE_PATH" ]; then
        echo "Embedding provisioning profile..."
        cp "$PROFILE_PATH" "$CONTENTS/embedded.provisionprofile"
    else
        echo -e "${RED}Error: App Store provisioning profile not found at:${NC}"
        echo "  $PROFILE_PATH"
        echo "Download it from the Apple Developer portal."
        exit 1
    fi
fi

# Create entitlements file
echo "Creating entitlements..."
if [ "$APP_STORE_BUILD" = true ]; then
    # App Store entitlements (requires App Sandbox)
    cat > "$BUILD_DIR/ScreenVeil.entitlements" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>com.apple.security.app-sandbox</key>
    <true/>
    <key>com.apple.security.device.camera</key>
    <true/>
    <key>com.apple.security.device.bluetooth</key>
    <true/>
    <key>com.apple.application-identifier</key>
    <string>KBF2YGT2KP.$BUNDLE_ID</string>
    <key>com.apple.developer.team-identifier</key>
    <string>KBF2YGT2KP</string>
</dict>
</plist>
EOF
else
    # Direct distribution entitlements (hardened runtime, no sandbox)
    cat > "$BUILD_DIR/ScreenVeil.entitlements" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>com.apple.security.device.camera</key>
    <true/>
</dict>
</plist>
EOF
fi

# Set executable permission
chmod +x "$MACOS_DIR/$APP_NAME"

# Strip extended attributes (e.g., com.apple.quarantine on files downloaded
# from the web). App Store upload rejects bundles containing xattrs with
# error 91109; notarization can also complain. Must run before signing.
xattr -cr "$APP_BUNDLE"

# Ad-hoc sign the app bundle for macOS Gatekeeper compatibility
echo "Signing app bundle..."
codesign --force --deep --sign - "$APP_BUNDLE"

# Verify the build
echo ""
echo "Verifying build..."
if [ -f "$MACOS_DIR/$APP_NAME" ]; then
    echo -e "${GREEN}Build successful!${NC}"
    echo ""
    echo "App bundle: $APP_BUNDLE"
    echo "Size: $(du -sh "$APP_BUNDLE" | cut -f1)"

    # Show architecture info
    echo "Architectures: $(lipo -archs "$MACOS_DIR/$APP_NAME")"
    echo ""

    # Optional: create release zip
    if [ "$1" == "--release" ]; then
        echo "Creating release archive..."
        RELEASE_NAME="$APP_NAME-v$VERSION.zip"
        # ditto preserves Sparkle.framework's symlinks; zip -r would flatten
        # them and break the code signature
        ditto -c -k --keepParent "$APP_BUNDLE" "$BUILD_DIR/$RELEASE_NAME"
        echo -e "${GREEN}Release archive created: $BUILD_DIR/$RELEASE_NAME${NC}"
    fi
else
    echo -e "${RED}Build failed!${NC}"
    exit 1
fi

echo ""
echo "To run the app:"
echo "  open $APP_BUNDLE"
echo ""
echo "To install:"
echo "  cp -r $APP_BUNDLE /Applications/"
