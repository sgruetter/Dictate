#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="${VERSION:-${APP_VERSION:-}}"

if [[ -z "$VERSION" ]]; then
    echo "Usage: VERSION=v0.1.0 NOTARY_PROFILE=<profile> $0" >&2
    exit 1
fi

TAG_NAME="v${VERSION#v}"
CLEAN_VERSION="${VERSION#v}"

if [[ ! "$CLEAN_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+([-.][A-Za-z0-9.]+)?$ ]]; then
    echo "Invalid version format: $VERSION (expected e.g. v0.1.0)" >&2
    exit 1
fi

if ! command -v gh >/dev/null 2>&1; then
    echo "GitHub CLI (gh) is required to publish releases." >&2
    exit 1
fi

if ! gh auth status >/dev/null 2>&1; then
    echo "GitHub CLI is not authenticated. Run 'gh auth login' first." >&2
    exit 1
fi

if [[ -z "${NOTARY_PROFILE:-}" && ( -z "${APPLE_API_KEY_PATH:-}" || -z "${APPLE_API_KEY_ID:-}" || -z "${APPLE_API_ISSUER_ID:-}" ) ]]; then
    echo "Notarization credentials are required to publish a public DMG." >&2
    echo "Set NOTARY_PROFILE=<keychain-profile> (or APPLE_API_KEY_PATH, APPLE_API_KEY_ID, APPLE_API_ISSUER_ID)." >&2
    exit 1
fi

if [[ -n "$(git -C "$ROOT_DIR" status --porcelain)" ]]; then
    echo "Working tree has uncommitted changes. Commit or stash changes before releasing." >&2
    exit 1
fi

RELEASE_NOTES_FILE="$(mktemp)"
trap 'rm -f "$RELEASE_NOTES_FILE"' EXIT
"$ROOT_DIR/scripts/check-changelog.sh" --extract "$CLEAN_VERSION" > "$RELEASE_NOTES_FILE"

echo "Running full verification suite..."
make -C "$ROOT_DIR" check

echo "Building, signing, notarizing, and packaging $TAG_NAME..."
APP_VERSION="$CLEAN_VERSION" REQUIRE_DEVELOPER_ID=1 "$ROOT_DIR/scripts/package-dmg.sh"

DMG_PATH="$ROOT_DIR/dist/Dictate-${CLEAN_VERSION}-arm64.dmg"
SHA256_PATH="${DMG_PATH}.sha256"
APPCAST_PATH="$ROOT_DIR/dist/appcast.xml"

RELEASE_FILES=("$DMG_PATH" "$SHA256_PATH")
PUBLIC_KEY="$(/usr/libexec/PlistBuddy -c "Print :SUPublicEDKey" "$ROOT_DIR/dist/Dictate.app/Contents/Info.plist" 2>/dev/null || true)"
if [[ -n "$PUBLIC_KEY" || -n "${SPARKLE_PRIVATE_KEY:-}" ]]; then
    TAG_NAME="$TAG_NAME" "$ROOT_DIR/scripts/generate-appcast.sh"
    RELEASE_FILES+=("$APPCAST_PATH")
fi

if ! git -C "$ROOT_DIR" rev-parse "$TAG_NAME" >/dev/null 2>&1; then
    git -C "$ROOT_DIR" tag -a "$TAG_NAME" -m "Release $TAG_NAME"
fi
git -C "$ROOT_DIR" push origin "$TAG_NAME"

echo "Publishing GitHub Release $TAG_NAME..."
gh release create "$TAG_NAME" \
    "${RELEASE_FILES[@]}" \
    --title "Dictate $TAG_NAME" \
    --notes-file "$RELEASE_NOTES_FILE"

echo "Published GitHub Release $TAG_NAME."
