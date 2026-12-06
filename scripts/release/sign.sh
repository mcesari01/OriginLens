#!/usr/bin/env bash
# (Re-)signs an app bundle with Developer ID, the Hardened Runtime and a secure timestamp.
# Normally the export step signs the app; use this after modifying a bundle or for manual builds.
# Usage: scripts/release/sign.sh path/to/OriginLens.app
source "$(dirname "$0")/common.sh"
load_env
require_vars DEVELOPER_ID_APPLICATION
APP="${1:?Usage: sign.sh path/to/OriginLens.app}"
ENTITLEMENTS="$REPO_ROOT/App/OriginLens/OriginLens.entitlements"
[[ -d "$APP" ]] || fail "$APP not found"

# Sign nested code first (inside-out), then the app itself.
while IFS= read -r -d '' nested; do
  log "Signing nested $(basename "$nested")"
  codesign --force --timestamp --options runtime --sign "$DEVELOPER_ID_APPLICATION" "$nested"
done < <(find "$APP/Contents" \( -name '*.framework' -o -name '*.dylib' -o -name '*.xpc' -o -name '*.appex' \) -print0)

log "Signing $APP"
codesign --force --timestamp --options runtime --entitlements "$ENTITLEMENTS" --sign "$DEVELOPER_ID_APPLICATION" "$APP"
codesign --verify --strict --verbose=2 "$APP"
