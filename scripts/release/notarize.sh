#!/usr/bin/env bash
# Submits a DMG or ZIP to Apple's notary service and waits for the result.
# Usage: scripts/release/notarize.sh path/to/OriginLens-x.y.z.dmg
source "$(dirname "$0")/common.sh"
load_env
require_vars NOTARY_KEYCHAIN_PROFILE
ARTIFACT="${1:?Usage: notarize.sh path/to/artifact.dmg|zip}"
[[ -f "$ARTIFACT" ]] || fail "$ARTIFACT not found"

log "Submitting $(basename "$ARTIFACT") for notarization"
RESULT="$(xcrun notarytool submit "$ARTIFACT" --keychain-profile "$NOTARY_KEYCHAIN_PROFILE" --wait --output-format json)"
echo "$RESULT"
STATUS="$(printf '%s' "$RESULT" | plutil -extract status raw -o - - 2>/dev/null || true)"
SUBMISSION="$(printf '%s' "$RESULT" | plutil -extract id raw -o - - 2>/dev/null || true)"
if [[ "$STATUS" != "Accepted" ]]; then
  [[ -n "$SUBMISSION" ]] && xcrun notarytool log "$SUBMISSION" --keychain-profile "$NOTARY_KEYCHAIN_PROFILE" || true
  fail "Notarization status: ${STATUS:-unknown}"
fi
log "Notarization accepted ($SUBMISSION)"
