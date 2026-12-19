#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_NAME="Dictate"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
ENTITLEMENTS="$ROOT_DIR/Config/Dictate.entitlements"
INFO_PLIST="$ROOT_DIR/Config/Info.plist"

detect_signing_identity() {
    if [[ -n "${SIGN_IDENTITY:-}" ]]; then
        echo "$SIGN_IDENTITY"
        return
    fi

    local identities
    identities="$(security find-identity -v -p codesigning 2>/dev/null || true)"

    local dev_id
    dev_id="$(echo "$identities" | sed -n 's/.*"\(Developer ID Application:[^"]*\)".*/\1/p' | head -n 1)"
    if [[ -n "$dev_id" ]]; then
        echo "$dev_id"
        return
    fi

    if [[ "${REQUIRE_DEVELOPER_ID:-0}" == "1" ]]; then
        echo "No Developer ID Application certificate found in Keychain (REQUIRE_DEVELOPER_ID=1)." >&2
        exit 1
    fi

    local apple_dev
    apple_dev="$(echo "$identities" | sed -n 's/.*"\(Apple Development:[^"]*\)".*/\1/p' | head -n 1)"
    if [[ -n "$apple_dev" ]]; then
        echo "$apple_dev"
        return
    fi

    echo "-"
}

sign_item() {
    local identity="$1"
    local target="$2"
    local with_entitlements="$3"
    local preserve_entitlements="${4:-0}"

    local args=(--force --options runtime --sign "$identity")
    if [[ "$identity" != "-" ]]; then
        args+=(--timestamp)
    fi
    if [[ "$with_entitlements" == "1" ]]; then
        args+=(--entitlements "$ENTITLEMENTS")
    elif [[ "$preserve_entitlements" == "1" ]]; then
        args+=(--preserve-metadata=entitlements)
    fi

    codesign "${args[@]}" "$target"
}

find_sparkle_framework() {
    local bin_dir="$1"
    local candidates=(
        "$bin_dir/Sparkle.framework"
        "$ROOT_DIR/.build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
    )
    for candidate in "${candidates[@]}"; do
        if [[ -d "$candidate" ]]; then
            echo "$candidate"
            return 0
        fi
    done
    local discovered
    discovered="$(find "$ROOT_DIR/.build" -path "*macos*Sparkle.framework" -type d 2>/dev/null | head -n 1 || true)"
    if [[ -n "$discovered" ]]; then
        echo "$discovered"
        return 0
    fi
    return 1
}

sign_sparkle_framework() {
    local identity="$1"
    local framework_root="$2"
    local version_dir="$framework_root/Versions/B"

    if [[ -d "$version_dir/XPCServices/Installer.xpc" ]]; then
        sign_item "$identity" "$version_dir/XPCServices/Installer.xpc" 0 0
    fi
    if [[ -d "$version_dir/XPCServices/Downloader.xpc" ]]; then
        sign_item "$identity" "$version_dir/XPCServices/Downloader.xpc" 0 1
    fi
    if [[ -f "$version_dir/Autoupdate" ]]; then
        sign_item "$identity" "$version_dir/Autoupdate" 0 0
    fi
    if [[ -d "$version_dir/Updater.app" ]]; then
        sign_item "$identity" "$version_dir/Updater.app" 0 0
    fi
    sign_item "$identity" "$framework_root" 0 0
}

MIN_MACOS_VERSION="$(/usr/libexec/PlistBuddy -c "Print :LSMinimumSystemVersion" "$INFO_PLIST")"
SDK_VERSION="$(xcrun --show-sdk-version)"

echo "Building release binary (arm64, macOS ${MIN_MACOS_VERSION}+ / SDK ${SDK_VERSION})..."
# Stamp the active macOS SDK version so macOS 26+ enables native Liquid Glass window chrome.
swift build --package-path "$ROOT_DIR" -c release --arch arm64 \
    -Xlinker -platform_version -Xlinker macos -Xlinker "$MIN_MACOS_VERSION" -Xlinker "$SDK_VERSION"

BIN_DIR="$(swift build --package-path "$ROOT_DIR" -c release --arch arm64 --show-bin-path)"
EXECUTABLE="$BIN_DIR/$APP_NAME"
if [[ ! -x "$EXECUTABLE" ]]; then
    echo "Release executable not found at $EXECUTABLE" >&2
    exit 1
fi

SPARKLE_SRC="$(find_sparkle_framework "$BIN_DIR" || true)"
if [[ -z "$SPARKLE_SRC" || ! -d "$SPARKLE_SRC" ]]; then
    echo "Sparkle.framework not found under $BIN_DIR or .build/artifacts." >&2
    exit 1
fi

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources" "$APP_BUNDLE/Contents/Frameworks"

cp "$EXECUTABLE" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
cp "$INFO_PLIST" "$APP_BUNDLE/Contents/Info.plist"

# Embed Sparkle.framework preserving internal framework symlinks and ensure the executable searches Contents/Frameworks.
ditto "$SPARKLE_SRC" "$APP_BUNDLE/Contents/Frameworks/Sparkle.framework"
if ! otool -l "$APP_BUNDLE/Contents/MacOS/$APP_NAME" | grep -q "@executable_path/../Frameworks"; then
    install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
fi

# Sync release version, build number, and optional Sparkle public key into the staged bundle when provided.
if [[ -n "${APP_VERSION:-}" ]]; then
    CLEAN_VERSION="${APP_VERSION#v}"
    if [[ ! "$CLEAN_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+([-.][A-Za-z0-9.]+)?$ ]]; then
        echo "Invalid APP_VERSION: $APP_VERSION" >&2
        exit 1
    fi
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $CLEAN_VERSION" "$APP_BUNDLE/Contents/Info.plist"
fi

if [[ -n "${BUILD_NUMBER:-}" ]]; then
    if [[ ! "$BUILD_NUMBER" =~ ^[0-9]+$ ]]; then
        echo "Invalid BUILD_NUMBER: $BUILD_NUMBER" >&2
        exit 1
    fi
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$APP_BUNDLE/Contents/Info.plist"
fi

if [[ -n "${SPARKLE_PUBLIC_KEY:-}" ]]; then
    /usr/libexec/PlistBuddy -c "Set :SUPublicEDKey $SPARKLE_PUBLIC_KEY" "$APP_BUNDLE/Contents/Info.plist"
fi

# Bundle license, third-party notices, and changelog for in-app release notes.
for resource_file in "$ROOT_DIR/LICENSE" "$ROOT_DIR/THIRD-PARTY-NOTICES.md" "$ROOT_DIR/CHANGELOG.md"; do
    if [[ -f "$resource_file" ]]; then
        cp "$resource_file" "$APP_BUNDLE/Contents/Resources/"
    fi
done

# Copy any SwiftPM resource bundles generated alongside the executable.
shopt -s nullglob
for bundle in "$BIN_DIR"/*.bundle; do
    cp -R "$bundle" "$APP_BUNDLE/Contents/Resources/"
done
shopt -u nullglob

echo "Generating AppIcon.icns..."
swift "$ROOT_DIR/scripts/generate-icon.swift" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"

IDENTITY="$(detect_signing_identity)"
if [[ "${REQUIRE_DEVELOPER_ID:-0}" == "1" && "$IDENTITY" != Developer\ ID\ Application:* ]]; then
    echo "Signing identity must be Developer ID Application when REQUIRE_DEVELOPER_ID=1 (got: $IDENTITY)." >&2
    exit 1
fi

echo "Signing $APP_BUNDLE inside-out with identity: $IDENTITY"

sign_sparkle_framework "$IDENTITY" "$APP_BUNDLE/Contents/Frameworks/Sparkle.framework"

# Sign any remaining nested code or resource bundles without top-level app entitlements (avoids deprecated --deep).
while IFS= read -r -d '' nested; do
    sign_item "$IDENTITY" "$nested" 0 0
done < <(
    find "$APP_BUNDLE/Contents" -mindepth 2 \
        -not -path "$APP_BUNDLE/Contents/Frameworks/Sparkle.framework*" \
        \( -name "*.dylib" -o -name "*.framework" -o -name "*.bundle" \) -print0
)

sign_item "$IDENTITY" "$APP_BUNDLE/Contents/MacOS/$APP_NAME" 1 0
sign_item "$IDENTITY" "$APP_BUNDLE" 1 0

codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"
echo "Bundled and verified: $APP_BUNDLE"
