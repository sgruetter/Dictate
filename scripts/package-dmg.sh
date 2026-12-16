#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/Dictate.app"
STAGING_DIR="$DIST_DIR/dmg-staging"

"$ROOT_DIR/scripts/bundle-app.sh"

VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP_BUNDLE/Contents/Info.plist")"
DMG_FILENAME="Dictate-${VERSION}-arm64.dmg"
DMG_PATH="$DIST_DIR/$DMG_FILENAME"
SHA256_PATH="${DMG_PATH}.sha256"

has_notary_credentials() {
    if [[ -n "${NOTARY_PROFILE:-}" ]]; then
        return 0
    fi
    if [[ -n "${APPLE_API_KEY_PATH:-}" && -n "${APPLE_API_KEY_ID:-}" && -n "${APPLE_API_ISSUER_ID:-}" ]]; then
        return 0
    fi
    return 1
}

submit_for_notarization() {
    local artifact="$1"
    if [[ -n "${NOTARY_PROFILE:-}" ]]; then
        xcrun notarytool submit "$artifact" --keychain-profile "$NOTARY_PROFILE" --wait
    else
        xcrun notarytool submit "$artifact" \
            --key "$APPLE_API_KEY_PATH" \
            --key-id "$APPLE_API_KEY_ID" \
            --issuer "$APPLE_API_ISSUER_ID" \
            --wait
    fi
}

# Notarize and staple the .app bundle before creating the DMG so offline Macs pass Gatekeeper too.
if has_notary_credentials; then
    APP_ZIP="$DIST_DIR/Dictate-${VERSION}-arm64.zip"
    rm -f "$APP_ZIP"
    echo "Notarizing and stapling $APP_BUNDLE..."
    ditto -c -k --keepParent "$APP_BUNDLE" "$APP_ZIP"
    submit_for_notarization "$APP_ZIP"
    rm -f "$APP_ZIP"
    xcrun stapler staple "$APP_BUNDLE"
    xcrun stapler validate "$APP_BUNDLE"
    spctl --assess --type execute --verbose=2 "$APP_BUNDLE"
fi

rm -rf "$STAGING_DIR" "$DMG_PATH" "$SHA256_PATH"
mkdir -p "$STAGING_DIR"
cp -R "$APP_BUNDLE" "$STAGING_DIR/Dictate.app"
ln -s /Applications "$STAGING_DIR/Applications"

echo "Creating $DMG_PATH..."
hdiutil create \
    -volname "Dictate" \
    -srcfolder "$STAGING_DIR" \
    -ov \
    -format UDZO \
    "$DMG_PATH"

rm -rf "$STAGING_DIR"

# Re-use SIGN_IDENTITY if provided; otherwise use the non-ad-hoc authority from the signed .app bundle.
DMG_SIGN_IDENTITY="${SIGN_IDENTITY:-}"
if [[ -z "$DMG_SIGN_IDENTITY" ]]; then
    DMG_SIGN_IDENTITY="$(codesign -dvv "$APP_BUNDLE" 2>&1 | sed -n 's/^Authority=//p' | head -n 1 || true)"
fi

if [[ -n "$DMG_SIGN_IDENTITY" && "$DMG_SIGN_IDENTITY" != "-" ]]; then
    echo "Signing $DMG_PATH with identity: $DMG_SIGN_IDENTITY"
    codesign --force --timestamp --sign "$DMG_SIGN_IDENTITY" "$DMG_PATH"
fi

if has_notary_credentials; then
    echo "Submitting $DMG_PATH for Apple notarization..."
    submit_for_notarization "$DMG_PATH"
    echo "Stapling notarization ticket to DMG..."
    xcrun stapler staple "$DMG_PATH"
    xcrun stapler validate "$DMG_PATH"
    spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG_PATH"
else
    echo "Skipping notarization (set NOTARY_PROFILE or APPLE_API_KEY_* to notarize and staple)."
fi

(
    cd "$DIST_DIR"
    shasum -a 256 "$DMG_FILENAME" > "$SHA256_PATH"
)

echo "Created DMG: $DMG_PATH"
echo "Created SHA-256: $SHA256_PATH"
cat "$SHA256_PATH"
