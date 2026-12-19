#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CHANGELOG="$ROOT_DIR/CHANGELOG.md"
INFO_PLIST="$ROOT_DIR/Config/Info.plist"

EXTRACT=0
TARGET_VERSION=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --extract)
            EXTRACT=1
            shift
            ;;
        -h|--help)
            echo "Usage: $0 [--extract] [version]" >&2
            exit 0
            ;;
        *)
            TARGET_VERSION="$1"
            shift
            ;;
    esac
done

if [[ ! -f "$CHANGELOG" ]]; then
    echo "CHANGELOG.md not found at $CHANGELOG." >&2
    exit 1
fi

if grep -qE '^## \[Unreleased\]$' "$CHANGELOG"; then
    UNRELEASED_SECTION="$(
        awk '
            BEGIN { in_section = 0 }
            $0 == "## [Unreleased]" { in_section = 1; next }
            in_section && ($0 ~ /^## \[/ || $0 ~ /^\[[^]]+\]:[[:space:]]/) { exit }
            in_section { print }
        ' "$CHANGELOG"
    )"
    if ! printf '%s\n' "$UNRELEASED_SECTION" | grep -qE '^- '; then
        echo "CHANGELOG.md has an empty '## [Unreleased]' heading. Remove it until unreleased entries exist." >&2
        exit 1
    fi
fi

if [[ -z "$TARGET_VERSION" ]]; then
    TARGET_VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$INFO_PLIST")"
fi

CLEAN_VERSION="${TARGET_VERSION#v}"
if [[ ! "$CLEAN_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+([-.][A-Za-z0-9.]+)?$ ]]; then
    echo "Invalid version format: $TARGET_VERSION (expected e.g. 0.2.0 or v0.2.0)" >&2
    exit 1
fi

SECTION="$(
    awk -v target="$CLEAN_VERSION" '
        BEGIN {
            in_section = 0
            found = 0
        }
        $0 ~ /^## \[/ {
            if (in_section) {
                exit
            }
            prefix = "## [" target "] - "
            if (index($0, prefix) == 1) {
                date_part = substr($0, length(prefix) + 1)
                if (date_part ~ /^[0-9]{4}-[0-9]{2}-[0-9]{2}$/) {
                    in_section = 1
                    found = 1
                    next
                }
            }
        }
        /^\[[^]]+\]:[[:space:]]/ {
            if (in_section) {
                exit
            }
        }
        in_section {
            print
        }
        END {
            if (!found) {
                exit 2
            }
        }
    ' "$CHANGELOG"
)" || {
    echo "CHANGELOG.md is missing a dated '## [$CLEAN_VERSION] - YYYY-MM-DD' section." >&2
    exit 1
}

if ! printf '%s\n' "$SECTION" | grep -qE '^- '; then
    echo "CHANGELOG.md section '## [$CLEAN_VERSION]' must contain at least one bullet entry." >&2
    exit 1
fi

if [[ "$EXTRACT" == "1" ]]; then
    printf '%s\n' "$SECTION" | awk '
        { lines[NR] = $0 }
        END {
            start = 1
            while (start <= NR && lines[start] ~ /^[[:space:]]*$/) start++
            end = NR
            while (end >= start && lines[end] ~ /^[[:space:]]*$/) end--
            for (i = start; i <= end; i++) print lines[i]
        }
    '
fi
