#!/usr/bin/env bash
# Verifies signature, Hardened Runtime, entitlements, notarization and Gatekeeper acceptance.
# Usage: scripts/release/verify.sh [--adhoc|--developer-id] path/to/OriginLens.app [path/to/OriginLens-x.y.z.dmg]
#
# With --adhoc the checks that only a paid Developer ID can satisfy (Apple authority, notarization,
# Gatekeeper acceptance) are reported instead of enforced: an ad-hoc build is expected to fail them.
source "$(dirname "$0")/common.sh"
load_env
take_signing_flag "${1:-}" && shift || true
APP="${1:?Usage: verify.sh path/to/OriginLens.app [dmg]}"
DMG="${2:-}"

log "codesign --verify"
codesign --verify --deep --strict --verbose=2 "$APP"

log "Hardened Runtime and identity"
DETAILS="$(codesign -dvvv "$APP" 2>&1)"
echo "$DETAILS" | grep -E "Authority=|TeamIdentifier=|flags=|Timestamp=" || true
echo "$DETAILS" | grep -q "flags=.*runtime" || fail "Hardened Runtime is not enabled"
if is_adhoc; then
  echo "$DETAILS" | grep -q "flags=.*adhoc" || fail "Expected an ad-hoc signature"
  warn "Ad-hoc signature: this build is not notarized and Gatekeeper will block it on other Macs."
else
  echo "$DETAILS" | grep -q "Authority=Developer ID Application" || fail "Not signed with a Developer ID Application certificate"
fi

log "Architectures"
ARCHS="$(lipo -archs "$APP/Contents/MacOS/$APP_NAME")"
echo "$ARCHS"
[[ "$ARCHS" == *arm64* && "$ARCHS" == *x86_64* ]] || fail "Not a universal build (arm64 + x86_64): $ARCHS"

log "Identity and links"
INFO="$APP/Contents/Info.plist"
BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$INFO")"
echo "$BUNDLE_ID $(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$INFO") ($(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$INFO"))"
[[ "$BUNDLE_ID" == "$ORIGINLENS_BUNDLE_IDENTIFIER" ]] || fail "Bundle identifier $BUNDLE_ID, expected $ORIGINLENS_BUNDLE_IDENTIFIER"
for key in OriginLensWebsiteURL OriginLensPrivacyURL OriginLensReleaseNotesURL OriginLensDownloadURL OriginLensContactURL OriginLensSupportURL; do
  value="$(/usr/libexec/PlistBuddy -c "Print $key" "$INFO" 2>/dev/null || true)"
  echo "$key = ${value:-(none)}"
  [[ -z "$value" || ( "$value" == https://* && "$value" != *example.com* && "$value" != *.invalid* ) ]] \
    || fail "$key is not a real https link: $value"
done

log "Test-only code"
# UI-test mode, fixtures and the screenshot automation are compiled only into Debug builds.
if strings -a "$APP/Contents/MacOS/$APP_NAME" | grep -q -E "OriginLensUITestMode|OriginLensSnapshotDirectory|ShowcaseHome|OriginLensFailDataErase"; then
  fail "The Release binary contains test-only code"
fi
echo "none found"

log "Entitlements"
ENTITLEMENTS="$(codesign -d --entitlements :- "$APP" 2>/dev/null)"
echo "$ENTITLEMENTS"
if echo "$ENTITLEMENTS" | grep -q "get-task-allow"; then fail "Release build must not contain get-task-allow"; fi
if echo "$ENTITLEMENTS" | grep -q "network.client"; then warn "Network client entitlement present; OriginLens should not need it"; fi

log "Gatekeeper (app)"
if is_adhoc; then
  spctl --assess --type execute --verbose=4 "$APP" || warn "Rejected by Gatekeeper, as expected for an ad-hoc build."
else
  spctl --assess --type execute --verbose=4 "$APP"
  xcrun stapler validate "$APP" || warn "App bundle has no stapled ticket (fine if the DMG is stapled)"
fi

if [[ -n "$DMG" ]]; then
  log "Gatekeeper (disk image)"
  if is_adhoc; then
    # An unsigned image opens without a Gatekeeper prompt; a signed one would be assessed and rejected.
    if codesign -dv "$DMG" >/dev/null 2>&1; then fail "The ad-hoc DMG must stay unsigned (see package-dmg.sh)"; fi
    hdiutil verify -quiet "$DMG"
  else
    codesign --verify --verbose=2 "$DMG"
    spctl --assess --type open --context context:primary-signature --verbose=4 "$DMG"
    xcrun stapler validate "$DMG"
  fi
fi

if is_adhoc; then
  log "Checks passed for an ad-hoc build (not notarized)"
else
  log "All checks passed"
fi
