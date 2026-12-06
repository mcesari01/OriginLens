#!/usr/bin/env bash
# Packages the exported app into a compressed DMG (and a ZIP for update feeds). The disk image opens to a window
# that shows where to drag the app and what macOS does the first time it opens (dmg/). With a Developer ID the DMG
# is signed; an ad-hoc build leaves it unsigned (see below).
# Usage: scripts/release/package-dmg.sh [--adhoc|--developer-id] [version]
source "$(dirname "$0")/common.sh"
load_env
take_signing_flag "${1:-}" && shift || true
is_adhoc || require_vars DEVELOPER_ID_APPLICATION
VERSION="${1:-$(marketing_version)}"
DIR="$(release_dir "$VERSION")"
APP="$DIR/export/$APP_NAME.app"
[[ -d "$APP" ]] || fail "Run build-archive.sh first ($APP missing)"

DMG="$DIR/$APP_NAME-$VERSION.dmg"
ZIP="$DIR/$APP_NAME-$VERSION.zip"
[[ ! -e "$DMG" ]] || fail "$DMG already exists; bump the version or move it aside"

# dmgbuild writes the window layout (background, icon positions) straight into the image, without scripting the
# Finder. It is installed once into build/tools, at the exact versions and hashes in dmg/requirements.txt.
DMGBUILD="$REPO_ROOT/build/tools/dmgbuild"
if [[ ! -x "$DMGBUILD/bin/dmgbuild" ]]; then
  PYTHON="$(command -v python3 || true)"
  [[ -n "$PYTHON" ]] && "$PYTHON" -c 'import sys; sys.exit(sys.version_info < (3, 10))' \
    || fail "Packaging needs Python 3.10 or later for dmgbuild (for example: brew install python)"
  log "Installing dmgbuild into build/tools (pinned versions, checked by hash)"
  rm -rf "$DMGBUILD"
  "$PYTHON" -m venv "$DMGBUILD"
  "$DMGBUILD/bin/pip" install --quiet --disable-pip-version-check --require-hashes --only-binary :all: \
    -r "$SCRIPT_DIR/dmg/requirements.txt"
fi

log "Drawing the disk image background"
BACKGROUND="$DIR/dmg-background"
rm -rf "$BACKGROUND"
swift "$SCRIPT_DIR/dmg/background.swift" "$BACKGROUND"

log "Creating $DMG"
"$DMGBUILD/bin/dmgbuild" -s "$SCRIPT_DIR/dmg/settings.py" \
  -D app="$APP" -D background="$BACKGROUND/background.png" -D icon="$APP/Contents/Resources/AppIcon.icns" \
  "$APP_NAME" "$DMG"

# dmgbuild copies the app with ditto but does not check the result, so check the copy inside the image.
MOUNT="$(mktemp -d)"
hdiutil attach -quiet -nobrowse -readonly -mountpoint "$MOUNT" "$DMG"
COPY_OK=true
codesign --verify --deep --strict "$MOUNT/$APP_NAME.app" || COPY_OK=false
[[ -L "$MOUNT/Applications" ]] || COPY_OK=false
hdiutil detach -quiet "$MOUNT"
[[ "$COPY_OK" == true ]] || { rm -f "$DMG"; fail "The app inside the disk image is missing, altered or unsigned"; }

if is_adhoc; then
  # Left unsigned on purpose. Gatekeeper assesses a downloaded disk image only when it carries a signature, and
  # an ad-hoc one always fails, so signing it would add a second "Open Anyway" in System Settings before the
  # one for the app. The app inside keeps its own ad-hoc signature.
  :
else
  codesign --force --timestamp --sign "$DEVELOPER_ID_APPLICATION" "$DMG"
fi

log "Creating $ZIP"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"
log "Packaged $DMG and $ZIP"
