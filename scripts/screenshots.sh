#!/usr/bin/env bash
# Renders the screenshots of the README and the website from the invented showcase Mac
# (App/OriginLens/Environment/ShowcaseHome.swift), in light and dark, and copies the chosen ones into
# docs/screenshots (with the window's shadow) and landing-page/assets/screenshots (without: the page frames them).
#
# Usage: scripts/screenshots.sh
# A Debug build without the App Sandbox, so the app can write into build/. Keep the screen unlocked and leave the
# Mac alone while it runs (about five minutes): a window photographed in the background is drawn inactive.
set -euo pipefail
cd "$(dirname "$0")/.."

OUT="build/screenshots/showcase"
APP="$PWD/build/Snapshots/Build/Products/Debug/OriginLens.app"
mkdir -p build
xcodebuild -project OriginLens.xcodeproj -scheme OriginLens -configuration Debug -derivedDataPath build/Snapshots \
  CODE_SIGN_ENTITLEMENTS= CODE_SIGN_IDENTITY=- build > build/screenshots-build.log 2>&1 \
  || { tail -20 build/screenshots-build.log; exit 1; }

rm -rf "$OUT"
mkdir -p "$OUT"
for appearance in light dark; do
  arguments=(
    -OriginLensUITestMode -OriginLensFixture showcase -OriginLensAuditSnapshots -OriginLensAuditStage showcase
    -OriginLensSnapshotDirectory "$PWD/$OUT"
    -AppleLanguages "(en)" -AppleLocale en_US -AppleShowScrollBars WhenScrolling
  )
  [[ "$appearance" == dark ]] && arguments+=(-OriginLensSnapshotDark)
  open -n "$APP" --args "${arguments[@]}"
  # A window photographed while another app is in front is drawn inactive, so OriginLens is brought back to the
  # front until it quits. Should it quit in between, this starts it again with the same arguments: harmless.
  sleep 3
  while pgrep -f "$APP/Contents/MacOS/OriginLens" >/dev/null; do
    if ! lsappinfo info -only name "$(lsappinfo front)" | grep -q '"OriginLens"'; then
      open "$APP" --args "${arguments[@]}"
    fi
    sleep 1
  done
done

# The close button is red only in the active window.
python3 scripts/screenshots-check.py "$OUT"

# Shot in build/screenshots/showcase : name in the README and on the website : width in pixels. The first is shown
# across the README, the others two by two; the website shows each at about 540 points. Twice the width they are
# shown at keeps them sharp on Retina displays.
readme=(s04-inspector-spotify-cache:explorer:2200 s01-overview:overview:1600 s05-suggestions:suggestions:1600
        s07-review:review:1600 s10-uninstall:uninstall:1600)
site=(s04-inspector-spotify-cache:explorer:1400 s05-suggestions:suggestions:1400 s07-review:review:1400)
copy() {
  local shot name width
  IFS=: read -r shot name width <<< "$1"
  cp "$OUT/$shot$2.png" "$3/$name$4.png"
  sips --resampleWidth "$width" "$3/$name$4.png" >/dev/null
}
for appearance in light dark; do
  for entry in "${readme[@]}"; do copy "$entry" "-shadow-$appearance" docs/screenshots "-$appearance"; done
  for entry in "${site[@]}"; do copy "$entry" "-$appearance" landing-page/assets/screenshots "-$appearance"; done
done
echo "Screenshots in docs/screenshots and landing-page/assets/screenshots; every shot in $OUT"
