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

    local args=(--force --options runtime --sign "$identity")
    if [[ "$identity" != "-" ]]; then
        args+=(--timestamp)
    fi
    if [[ "$with_entitlements" == "1" ]]; then
        args+=(--entitlements "$ENTITLEMENTS")
    fi

    codesign "${args[@]}" "$target"
}

echo "Building release binary (arm64)..."
swift build --package-path "$ROOT_DIR" -c release --arch arm64

BIN_DIR="$(swift build --package-path "$ROOT_DIR" -c release --arch arm64 --show-bin-path)"
EXECUTABLE="$BIN_DIR/$APP_NAME"
if [[ ! -x "$EXECUTABLE" ]]; then
    echo "Release executable not found at $EXECUTABLE" >&2
    exit 1
fi

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$EXECUTABLE" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
cp "$INFO_PLIST" "$APP_BUNDLE/Contents/Info.plist"

# Sync release version and build number into the staged bundle when provided.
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

# Bundle license and third-party notices required for binary redistribution.
for notice_file in "$ROOT_DIR/LICENSE" "$ROOT_DIR/THIRD-PARTY-NOTICES.md"; do
    if [[ -f "$notice_file" ]]; then
        cp "$notice_file" "$APP_BUNDLE/Contents/Resources/"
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

# Sign nested code and bundles first without top-level app entitlements (avoids deprecated --deep).
while IFS= read -r -d '' nested; do
    sign_item "$IDENTITY" "$nested" 0
done < <(find "$APP_BUNDLE/Contents" -mindepth 2 \( -name "*.dylib" -o -name "*.framework" -o -name "*.bundle" \) -print0)

sign_item "$IDENTITY" "$APP_BUNDLE/Contents/MacOS/$APP_NAME" 1
sign_item "$IDENTITY" "$APP_BUNDLE" 1

codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"
echo "Bundled and verified: $APP_BUNDLE"
