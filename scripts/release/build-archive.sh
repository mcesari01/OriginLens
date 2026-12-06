#!/usr/bin/env bash
# Builds a Release archive and exports the app.
#
# Usage: scripts/release/build-archive.sh [--adhoc|--developer-id]
#   --developer-id (default) exports a Developer ID-signed app; needs a paid Apple Developer Program
#                  membership and a "Developer ID Application" certificate in the login keychain.
#   --adhoc        signs the app with an ad-hoc signature. Free, but it cannot be notarized.
source "$(dirname "$0")/common.sh"
load_env
take_signing_flag "${1:-}" || true

require_vars ORIGINLENS_BUNDLE_IDENTIFIER
is_adhoc || require_vars ORIGINLENS_TEAM_ID
for url in WEBSITE_URL PRIVACY_URL RELEASE_NOTES_URL DOWNLOAD_URL DOWNLOAD_BASE_URL; do require_https "$url"; done
# Support and contact are optional: left empty, the app shows no link to them at all.
for url in SUPPORT_URL CONTACT_URL; do [[ -z "${!url:-}" ]] || require_https "$url"; done

VERSION="$(marketing_version)"
DIR="$(release_dir "$VERSION")"
prepare_release_dir "$DIR"
ARCHIVE="$DIR/$APP_NAME.xcarchive"
ENTITLEMENTS="$REPO_ROOT/App/OriginLens/OriginLens.entitlements"

SETTINGS=(
  ORIGINLENS_BUNDLE_IDENTIFIER="$ORIGINLENS_BUNDLE_IDENTIFIER"
  ORIGINLENS_SUPPORT_URL="$(xcconfig_url "${SUPPORT_URL:-}")"
  ORIGINLENS_WEBSITE_URL="$(xcconfig_url "$WEBSITE_URL")"
  ORIGINLENS_PRIVACY_URL="$(xcconfig_url "$PRIVACY_URL")"
  ORIGINLENS_RELEASE_NOTES_URL="$(xcconfig_url "$RELEASE_NOTES_URL")"
  ORIGINLENS_CONTACT_URL="$(xcconfig_url "${CONTACT_URL:-}")"
  ORIGINLENS_DOWNLOAD_URL="$(xcconfig_url "$DOWNLOAD_URL")"
)

if is_adhoc; then
  warn "Ad-hoc signing: the app will NOT be notarized and Gatekeeper will warn on other Macs."
  SETTINGS+=(
    CODE_SIGN_IDENTITY=-
    CODE_SIGN_STYLE=Manual
    DEVELOPMENT_TEAM=
    PROVISIONING_PROFILE_SPECIFIER=
    OTHER_CODE_SIGN_FLAGS=
  )
else
  SETTINGS+=(
    DEVELOPMENT_TEAM="$ORIGINLENS_TEAM_ID"
    ORIGINLENS_TEAM_ID="$ORIGINLENS_TEAM_ID"
  )
fi

log "Archiving $APP_NAME $VERSION ($RELEASE_SIGNING)"
xcodebuild archive \
  -project "$PROJECT" \
  -scheme "$SCHEME" \
  -configuration Release \
  -destination 'generic/platform=macOS' \
  -archivePath "$ARCHIVE" \
  "${SETTINGS[@]}" \
  | { if command -v xcbeautify >/dev/null; then xcbeautify; else cat; fi; }

if is_adhoc; then
  # -exportArchive only knows about real distribution certificates, so the ad-hoc path takes the app
  # straight out of the archive and re-signs it with the Hardened Runtime and the sandbox entitlements.
  log "Exporting ad-hoc signed app"
  mkdir -p "$DIR/export"
  ditto "$ARCHIVE/Products/Applications/$APP_NAME.app" "$DIR/export/$APP_NAME.app"
  codesign --force --options runtime --timestamp=none \
    --entitlements "$ENTITLEMENTS" --sign - "$DIR/export/$APP_NAME.app"
else
  EXPORT_OPTIONS="$DIR/ExportOptions.plist"
  sed -e "s/__TEAM_ID__/$ORIGINLENS_TEAM_ID/g" "$SCRIPT_DIR/ExportOptions.plist.template" > "$EXPORT_OPTIONS"
  log "Exporting Developer ID-signed app"
  xcodebuild -exportArchive \
    -archivePath "$ARCHIVE" \
    -exportOptionsPlist "$EXPORT_OPTIONS" \
    -exportPath "$DIR/export"
fi

[[ -d "$DIR/export/$APP_NAME.app" ]] || fail "Export did not produce $APP_NAME.app"
log "Exported $DIR/export/$APP_NAME.app"
