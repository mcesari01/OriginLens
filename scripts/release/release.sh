#!/usr/bin/env bash
# Full direct-distribution release: archive → export → DMG/ZIP → (notarize → staple) → verify → checksums →
# release notes. It publishes nothing: scripts/release/publish-site.sh does that, and only for artifacts this
# script verified (the VERIFIED record) and once the manual checks for the version are recorded.
#
# Usage: scripts/release/release.sh [--adhoc|--developer-id] [--skip-notarization]
#
# --adhoc is the free path: no Apple Developer Program membership, no notarization. The artifacts are
# usable, but macOS blocks them on first launch until the user allows them in System Settings.
source "$(dirname "$0")/common.sh"
load_env
take_signing_flag "${1:-}" && shift || true

SKIP_NOTARIZATION=false
[[ "${1:-}" == "--skip-notarization" ]] && SKIP_NOTARIZATION=true
is_adhoc && SKIP_NOTARIZATION=true

log "Running package tests"
swift test --package-path "$REPO_ROOT/OriginLensKit"

"$SCRIPT_DIR/build-archive.sh"
VERSION="$(marketing_version)"
DIR="$(release_dir "$VERSION")"
APP="$DIR/export/$APP_NAME.app"

"$SCRIPT_DIR/package-dmg.sh" "$VERSION"
DMG="$DIR/$APP_NAME-$VERSION.dmg"
ZIP="$DIR/$APP_NAME-$VERSION.zip"

if [[ "$SKIP_NOTARIZATION" == false ]]; then
  "$SCRIPT_DIR/notarize.sh" "$DMG"
  "$SCRIPT_DIR/staple.sh" "$DMG"
  # The ZIP cannot be stapled; notarize the app inside it separately if you distribute ZIPs.
elif is_adhoc; then
  warn "Ad-hoc release: not notarized. Other Macs need System Settings > Privacy & Security > Open Anyway."
else
  warn "Skipping notarization: the result will be blocked by Gatekeeper on other Macs."
fi

"$SCRIPT_DIR/verify.sh" "$APP" "$DMG"
"$SCRIPT_DIR/checksum.sh" "$DMG" "$ZIP"
"$SCRIPT_DIR/release-notes.sh" "$VERSION"

# What passed the checks above, and exactly which bytes: publish-site.sh refuses anything else.
{
  echo "version=$VERSION"
  echo "build=$(build_number)"
  echo "signing=$RELEASE_SIGNING"
  echo "verified=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  (cd "$DIR" && shasum -a 256 "$(basename "$DMG")" "$(basename "$ZIP")")
} > "$DIR/VERIFIED"
log "Recorded the verified artifacts in $DIR/VERIFIED"
log "Release artifacts are in $DIR"
