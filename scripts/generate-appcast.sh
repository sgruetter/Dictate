#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/Dictate.app"
INFO_PLIST="$APP_BUNDLE/Contents/Info.plist"
GITHUB_REPO="${GITHUB_REPOSITORY:-sgruetter/dictate}"

if [[ ! -f "$INFO_PLIST" ]]; then
    echo "Bundled Info.plist not found at $INFO_PLIST. Run scripts/package-dmg.sh first." >&2
    exit 1
fi

VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$INFO_PLIST")"
BUILD_NUMBER="$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$INFO_PLIST")"
MIN_SYSTEM_VERSION="$(/usr/libexec/PlistBuddy -c "Print :LSMinimumSystemVersion" "$INFO_PLIST")"
TAG_NAME="${TAG_NAME:-v${VERSION}}"
DMG_FILENAME="Dictate-${VERSION}-arm64.dmg"
DMG_PATH="$DIST_DIR/$DMG_FILENAME"
APPCAST_PATH="$DIST_DIR/appcast.xml"

if [[ ! -f "$DMG_PATH" ]]; then
    echo "Release DMG not found at $DMG_PATH." >&2
    exit 1
fi

find_sign_update() {
    if [[ -n "${SPARKLE_SIGN_UPDATE:-}" && -x "$SPARKLE_SIGN_UPDATE" ]]; then
        echo "$SPARKLE_SIGN_UPDATE"
        return 0
    fi
    local candidate="$ROOT_DIR/.build/artifacts/sparkle/Sparkle/bin/sign_update"
    if [[ -x "$candidate" ]]; then
        echo "$candidate"
        return 0
    fi
    local discovered
    discovered="$(find "$ROOT_DIR/.build" -path "*/bin/sign_update" -type f -perm +111 2>/dev/null | head -n 1 || true)"
    if [[ -n "$discovered" ]]; then
        echo "$discovered"
        return 0
    fi
    return 1
}

SIGN_UPDATE="$(find_sign_update || true)"
if [[ -z "$SIGN_UPDATE" ]]; then
    echo "Sparkle sign_update binary not found under .build/artifacts. Run swift package resolve first." >&2
    exit 1
fi

if [[ -n "${SPARKLE_PRIVATE_KEY:-}" ]]; then
    ED_SIGNATURE="$(printf '%s\n' "$SPARKLE_PRIVATE_KEY" | "$SIGN_UPDATE" -p --ed-key-file - "$DMG_PATH")"
else
    ED_SIGNATURE="$("$SIGN_UPDATE" -p "$DMG_PATH")"
fi

ED_SIGNATURE="$(printf '%s' "$ED_SIGNATURE" | tr -d '\r\n')"
if [[ -z "$ED_SIGNATURE" ]]; then
    echo "Failed to produce Sparkle EdDSA signature for $DMG_PATH." >&2
    exit 1
fi

BYTE_LENGTH="$(stat -f%z "$DMG_PATH")"
PUB_DATE="$(LC_ALL=C date -u "+%a, %d %b %Y %H:%M:%S +0000")"
DOWNLOAD_URL="https://github.com/${GITHUB_REPO}/releases/download/${TAG_NAME}/${DMG_FILENAME}"
RELEASE_NOTES_URL="https://github.com/${GITHUB_REPO}/releases/tag/${TAG_NAME}"

cat > "$APPCAST_PATH" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" xmlns:dc="http://purl.org/dc/elements/1.1/">
    <channel>
        <title>Dictate Updates</title>
        <description>Signed macOS updates for Dictate.</description>
        <language>en</language>
        <item>
            <title>Dictate ${TAG_NAME}</title>
            <pubDate>${PUB_DATE}</pubDate>
            <sparkle:version>${BUILD_NUMBER}</sparkle:version>
            <sparkle:shortVersionString>${VERSION}</sparkle:shortVersionString>
            <sparkle:minimumSystemVersion>${MIN_SYSTEM_VERSION}</sparkle:minimumSystemVersion>
            <sparkle:fullReleaseNotesLink>${RELEASE_NOTES_URL}</sparkle:fullReleaseNotesLink>
            <enclosure url="${DOWNLOAD_URL}" length="${BYTE_LENGTH}" type="application/octet-stream" sparkle:edSignature="${ED_SIGNATURE}" />
        </item>
    </channel>
</rss>
EOF

echo "Generated Sparkle appcast: $APPCAST_PATH"
