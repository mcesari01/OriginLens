#!/usr/bin/env bash
# Staples the notarization ticket so Gatekeeper can verify the download offline.
# Usage: scripts/release/staple.sh path/to/OriginLens-x.y.z.dmg [path/to/OriginLens.app]
source "$(dirname "$0")/common.sh"
(( $# > 0 )) || fail "Usage: staple.sh artifact [artifact...]"
for artifact in "$@"; do
  log "Stapling $(basename "$artifact")"
  xcrun stapler staple "$artifact"
  xcrun stapler validate "$artifact"
done
