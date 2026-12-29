#!/bin/bash

# Exit on error
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd -P)"

# Default parameters
APP_PATH="$HOME/Downloads/ADFinder.app"
DMG_PATH="$HOME/Downloads/ADFinder.dmg" # Will be modified with version and build
README_PATH=""
ENTITLEMENTS_PATH=""
SKIP_SIGN=0
BACKGROUND_IMAGE="$SCRIPT_DIR/dmg_assets/dmg-background.png"
VOLUME_ICON="$SCRIPT_DIR/dmg_assets/dmg-icon.icns"
VOLUME_NAME="App Installer"
WINDOW_POS_X=200
WINDOW_POS_Y=120
WINDOW_WIDTH=1200
WINDOW_HEIGHT=600
ICON_SIZE=100
APP_POS_X=200
APP_POS_Y=190
README_POS_X=400
README_POS_Y=190
APP_LINK_POS_X=600
APP_LINK_POS_Y=185
MIN_SPACE_MB=1024

# Usage function
usage() {
    echo "Usage: $0 --readme <readme_path> [--entitlements <path>] [--skip-sign] [--app <app_path>] [--dmg <dmg_path>] [--background <background_path>] [--volicon <volicon_path>]"
    echo "Required:"
    echo "  --readme <readme_path>   Path to the README file to include in the DMG"
    echo "Optional:"
    echo "  --entitlements <path>    Entitlements to preserve when ad-hoc signing"
    echo "  --skip-sign              Do not re-sign the app bundle (use when already signed)"
    echo "  --app <app_path>         Path to the app (default: $APP_PATH)"
    echo "  --dmg <dmg_path>         Path to the output DMG (default: $DMG_PATH)"
    echo "  --background <path>      Path to the background image (default: $BACKGROUND_IMAGE)"
    echo "  --volicon <path>         Path to the volume icon (default: $VOLUME_ICON)"
    exit 1
}

# Parse parameters
while [[ "$#" -gt 0 ]]; do
    case $1 in
        --app) APP_PATH="$2"; shift 2 ;;
        --dmg) DMG_PATH="$2"; shift 2 ;;
        --readme) README_PATH="$2"; shift 2 ;;
        --entitlements) ENTITLEMENTS_PATH="$2"; shift 2 ;;
        --skip-sign) SKIP_SIGN=1; shift ;;
        --background) BACKGROUND_IMAGE="$2"; shift 2 ;;
        --volicon) VOLUME_ICON="$2"; shift 2 ;;
        *) usage ;;
    esac
done

# Validate required parameters
if [ -z "$README_PATH" ]; then
    echo "Error: --readme parameter is required" >&2
    usage
fi

# Auto-detect project entitlements when signing standalone if none explicitly passed.
if [ "$SKIP_SIGN" -eq 0 ] && [ -z "$ENTITLEMENTS_PATH" ] && [ -f "$SCRIPT_DIR/../ADFinder/ADFinder.entitlements" ]; then
    ENTITLEMENTS_PATH="$SCRIPT_DIR/../ADFinder/ADFinder.entitlements"
fi

# Derive app name dynamically
APP_NAME=$(basename "$APP_PATH")
VOLUME_NAME="${APP_NAME%.app} Installer"

# Extract app version and build number from Info.plist
INFO_PLIST="$APP_PATH/Contents/Info.plist"
if [ ! -f "$INFO_PLIST" ]; then
    echo "Error: Info.plist not found at $INFO_PLIST" >&2
    exit 1
fi

APP_VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$INFO_PLIST" 2>/dev/null)
if [ -z "$APP_VERSION" ]; then
    echo "Error: Could not retrieve CFBundleShortVersionString from $INFO_PLIST" >&2
    exit 1
fi
BUILD_NUMBER=$(/usr/libexec/PlistBuddy -c "Print CFBundleVersion" "$INFO_PLIST" 2>/dev/null)
if [ -z "$BUILD_NUMBER" ]; then
    echo "Error: Could not retrieve CFBundleVersion from $INFO_PLIST" >&2
    exit 1
fi

# Modify DMG_PATH to include version and build number (e.g., ADFinder-1.0_387.dmg)
DMG_DIR=$(dirname "$DMG_PATH")
DMG_BASE=$(basename "$DMG_PATH" .dmg)
DMG_PATH="$DMG_DIR/${DMG_BASE}-${APP_VERSION}_${BUILD_NUMBER}.dmg"

echo "APP_NAME: $APP_NAME"
echo "APP_PATH: $APP_PATH"
echo "APP_VERSION: $APP_VERSION"
echo "BUILD_NUMBER: $BUILD_NUMBER"
echo "DMG_PATH: $DMG_PATH"
echo "README_PATH: $README_PATH"
echo "BACKGROUND_IMAGE: $BACKGROUND_IMAGE"
echo "VOLUME_ICON: $VOLUME_ICON"
echo "VOLUME_NAME: $VOLUME_NAME"

# Verify inputs
if [ ! -d "$APP_PATH" ]; then
    echo "Error: App not found at $APP_PATH" >&2
    exit 1
fi
if [ ! -f "$README_PATH" ]; then
    echo "Error: README file not found at $README_PATH" >&2
    exit 1
fi
if [ ! -f "$BACKGROUND_IMAGE" ]; then
    echo "Error: Background image not found at $BACKGROUND_IMAGE" >&2
    exit 1
fi
if [ ! -f "$VOLUME_ICON" ]; then
    echo "Error: Volume icon not found at $VOLUME_ICON" >&2
    exit 1
fi
if [ -n "$ENTITLEMENTS_PATH" ] && [ ! -f "$ENTITLEMENTS_PATH" ]; then
    echo "Error: Entitlements file not found at $ENTITLEMENTS_PATH" >&2
    exit 1
fi

if [ -f "$DMG_PATH" ]; then
    echo "DMG file already exists at $DMG_PATH. Overwriting."
    rm -f "$DMG_PATH"
fi

# Check disk space (integer MB via df -k to avoid awk scientific notation)
DMG_DIR=$(dirname "$DMG_PATH")
AVAILABLE_SPACE=$(df -Pk "$DMG_DIR" | tail -1 | awk '{print int($4 / 1024)}')
if [ "$AVAILABLE_SPACE" -lt "$MIN_SPACE_MB" ]; then
    echo "Error: Insufficient disk space. At least $MIN_SPACE_MB MB is required, but only ${AVAILABLE_SPACE} MB is available." >&2
    exit 1
fi

# Verify create-dmg is installed (never invoke brew implicitly in offline packaging scripts).
if ! command -v create-dmg &> /dev/null; then
    echo "Error: create-dmg not found. Install it first (e.g. 'brew install create-dmg')." >&2
    exit 1
fi

# Self-sign the app (without --deep!) so Sparkle's nested helpers retain their
# original unsandboxed entitlements while preserving the app's sandbox contract.
if [ "$SKIP_SIGN" -eq 0 ]; then
    echo "Self-signing the app..."
    if [ -d "$APP_PATH/Contents/Frameworks/Sparkle.framework" ]; then
        codesign --sign - --force "$APP_PATH/Contents/Frameworks/Sparkle.framework" || {
            echo "Error: Failed to sign embedded Sparkle.framework" >&2
            exit 1
        }
    fi
    if [ -n "$ENTITLEMENTS_PATH" ]; then
        BUNDLE_IDENTIFIER=$(/usr/libexec/PlistBuddy -c "Print CFBundleIdentifier" "$INFO_PLIST")
        RESOLVED_ENTITLEMENTS=$(mktemp)
        sed "s/\$(PRODUCT_BUNDLE_IDENTIFIER)/${BUNDLE_IDENTIFIER}/g" "$ENTITLEMENTS_PATH" > "$RESOLVED_ENTITLEMENTS"
        if ! codesign --sign - --force --entitlements "$RESOLVED_ENTITLEMENTS" "$APP_PATH"; then
            rm -f "$RESOLVED_ENTITLEMENTS"
            echo "Error: Code signing failed" >&2
            exit 1
        fi
        rm -f "$RESOLVED_ENTITLEMENTS"
    else
        codesign --sign - --force "$APP_PATH" || {
            echo "Error: Code signing failed" >&2
            exit 1
        }
    fi
    codesign --verify --deep --strict "$APP_PATH" || {
        echo "Error: Code signature verification failed" >&2
        exit 1
    }
    INSTALLER_XPC="$APP_PATH/Contents/Frameworks/Sparkle.framework/Versions/B/XPCServices/Installer.xpc"
    if [ -e "$INSTALLER_XPC" ]; then
        if codesign -d --entitlements - --xml "$INSTALLER_XPC" 2>/dev/null | grep -Fq "com.apple.security.app-sandbox"; then
            echo "Error: Installer.xpc must not carry com.apple.security.app-sandbox" >&2
            exit 1
        fi
    fi
fi

# Create temporary source folder
TEMP_DIR=$(mktemp -d)
echo "TEMP_DIR: $TEMP_DIR"
trap 'rm -rf "$TEMP_DIR"' EXIT

# Copy app and README
cp -R "$APP_PATH" "$TEMP_DIR/"
README_FILENAME=$(basename "$README_PATH")
cp "$README_PATH" "$TEMP_DIR/$README_FILENAME"

# Create DMG
if ! create-dmg \
    --volname "$VOLUME_NAME" \
    --volicon "$VOLUME_ICON" \
    --background "$BACKGROUND_IMAGE" \
    --window-pos "$WINDOW_POS_X" "$WINDOW_POS_Y" \
    --window-size "$WINDOW_WIDTH" "$WINDOW_HEIGHT" \
    --icon-size "$ICON_SIZE" \
    --icon "$APP_NAME" "$APP_POS_X" "$APP_POS_Y" \
    --icon "$README_FILENAME" "$README_POS_X" "$README_POS_Y" \
    --hide-extension "$APP_NAME" \
    --app-drop-link "$APP_LINK_POS_X" "$APP_LINK_POS_Y" \
    --no-internet-enable \
    "$DMG_PATH" \
    "$TEMP_DIR"; then
    echo "Error: Failed to create DMG" >&2
    exit 1
fi

echo "gendmg.sh: DMG created at: $DMG_PATH"
ls -lh "$DMG_PATH"
