#!/usr/bin/env bash
# Installs a build of OriginLens into /Applications on this Mac, for testing it the way users run it.
#
# A copy made here never passes through a download, so it carries no quarantine flag and Gatekeeper asks
# nothing. It is re-signed with the Apple Development certificate in the login keychain when there is one (a
# free Apple ID is enough): macOS remembers Full Disk Access for that signature, so the permission survives the
# next build. Without the certificate the ad-hoc signature stays, and every new build needs Full Disk Access
# again. The copies meant for other people are the unchanged ad-hoc artifacts from release.sh.
#
# Usage: scripts/release/install-local.sh [path/to/OriginLens.app]
#        (default: this version's export from release.sh; LOCAL_SIGNING_IDENTITY overrides the certificate)
source "$(dirname "$0")/common.sh"

APP="${1:-$(release_dir "$(marketing_version)")/export/$APP_NAME.app}"
[[ -d "$APP" ]] || fail "No app at $APP; run scripts/release/release.sh --adhoc first"
DEST="/Applications/$APP_NAME.app"
ENTITLEMENTS="$REPO_ROOT/App/OriginLens/OriginLens.entitlements"

if pgrep -xq "$APP_NAME"; then
  fail "$APP_NAME is running. Quit it (⌘Q), then run this again."
fi

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/$APP_NAME.app"

IDENTITY="${LOCAL_SIGNING_IDENTITY:-$(security find-identity -v -p codesigning | awk -F'"' '/"Apple Development: / { print $2; exit }')}"
if [[ -n "$IDENTITY" ]]; then
  log "Signing with “${IDENTITY}”"
  codesign --force --options runtime --timestamp=none --entitlements "$ENTITLEMENTS" --sign "$IDENTITY" "$STAGE/$APP_NAME.app"
else
  warn "No Apple Development certificate found: keeping the ad-hoc signature, so Full Disk Access has to be granted again."
fi
codesign --verify --strict "$STAGE/$APP_NAME.app"

rm -rf "$DEST"
ditto "$STAGE/$APP_NAME.app" "$DEST"
log "Installed $APP_NAME $(defaults read "$DEST/Contents/Info" CFBundleShortVersionString) at $DEST"
