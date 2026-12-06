#!/usr/bin/env bash
# Generates the release notes for a version, from its CHANGELOG.md section.
# Usage: scripts/release/release-notes.sh [version]
#
# It never touches the website: landing-page/ changes only in publish-site.sh, once the artifacts exist, have been
# verified and the manual checks are recorded, so the site cannot advertise a version before it is downloadable.
source "$(dirname "$0")/common.sh"
load_env
VERSION="${1:-$(marketing_version)}"
BUILD="$(build_number)"
DIR="$(release_dir "$VERSION")"
DMG="$DIR/$APP_NAME-$VERSION.dmg"
NOTES="$DIR/RELEASE_NOTES.md"
mkdir -p "$DIR"

CHECKSUM="REPLACE_WITH_SHA256"
if [[ -f "$DMG" ]]; then
  CHECKSUM="$(shasum -a 256 "$DMG" | awk '{print $1}')"
fi
DOWNLOAD_URL="${DOWNLOAD_BASE_URL:-https://github.com/mcesari01/OriginLens/releases/download}/v$VERSION/$APP_NAME-$VERSION.dmg"

# Says what the artifact actually is. A build that was not notarized must not claim that it was.
SIGNING_NOTE="**Public beta.** This build has an ad-hoc signature (no Apple Developer ID) and is **not** notarized by Apple. The disk image opens normally; macOS blocks the app on its first launch: open System Settings > Privacy & Security and choose \"Open Anyway\" (an administrator name and password may be needed). macOS asks again after each update, and Full Disk Access, if you turned it on, may need to be removed and added again in System Settings > Privacy & Security > Full Disk Access."
if [[ -f "$DMG" ]] && xcrun stapler validate "$DMG" >/dev/null 2>&1; then
  SIGNING_NOTE="The app is signed with a Developer ID certificate and notarized by Apple."
fi

# What users read comes from CHANGELOG.md when it has a section for this version; the git log is only a
# fallback, because commit subjects are written for developers.
CHANGES=""
CHANGELOG="$REPO_ROOT/CHANGELOG.md"
if [[ -f "$CHANGELOG" ]]; then
  CHANGES="$(awk -v version="## $VERSION" '
    $0 == version { collecting = 1; next }
    collecting && /^## / { exit }
    collecting { print }
  ' "$CHANGELOG" | sed -e '/./,$!d' | awk 'BEGIN { blank = 0 } { lines[NR] = $0 } END { last = NR; while (last > 0 && lines[last] ~ /^[[:space:]]*$/) last--; for (i = 1; i <= last; i++) print lines[i] }')"
fi
if [[ -z "$CHANGES" ]]; then
  CHANGES="- See the changelog for details."
  if git -C "$REPO_ROOT" rev-parse --git-dir >/dev/null 2>&1; then
    PREVIOUS_TAG="$(git -C "$REPO_ROOT" describe --tags --abbrev=0 2>/dev/null || true)"
    RANGE="${PREVIOUS_TAG:+$PREVIOUS_TAG..}HEAD"
    CHANGES="$(git -C "$REPO_ROOT" log --pretty='- %s' "$RANGE" 2>/dev/null | head -50 || true)"
  fi
fi

cat > "$NOTES" <<NOTES_EOF
# OriginLens $VERSION ($BUILD)

Public beta. Free download — no account, no locked features.

## Requirements
- Intended for macOS 14 Sonoma or later on Apple silicon and Intel.
- See the [version-specific QA record](https://github.com/mcesari01/OriginLens/blob/v$VERSION/docs/qa/QA-$VERSION.md) for platform coverage.

## Changes
$CHANGES

## Download
- [$APP_NAME-$VERSION.dmg]($DOWNLOAD_URL)
- SHA-256: \`$CHECKSUM\`

Verify after downloading:

\`\`\`
shasum -a 256 ~/Downloads/$APP_NAME-$VERSION.dmg
\`\`\`

$SIGNING_NOTE

Download page: ${PUBLIC_SITE_URL:-https://originlens.pages.dev}
Always the newest version: ${PUBLIC_SITE_URL:-https://originlens.pages.dev}/download
NOTES_EOF
log "Wrote $NOTES"
