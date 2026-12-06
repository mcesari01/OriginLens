#!/usr/bin/env bash
# Publishes a built release: uploads artifacts to GitHub Releases, points the website at them,
# writes the same values into the pages for visitors without JavaScript, and adds the release notes.
#
# Usage: scripts/release/publish-site.sh [--adhoc|--developer-id] [version]
#
# It refuses to publish unless
#   - scripts/release/release.sh verified exactly these files (build/release/<version>/VERIFIED);
#   - the privacy policy has no placeholder text and no OWNER-REVIEW marker left;
#   - the manual checks for the version are recorded in docs/qa/QA-<version>.md: every blocking one PASS, with
#     what was observed written down, and none FAIL. Blocking checks cannot be waived, and automated tests on
#     invented data do not stand in for them.
# The release notes for the site are written beforehand in landing-page/release-notes/<version>.html.
#
# The site and source repository are public. A Developer ID
# build is published only once Apple has notarized it. An ad-hoc build — the free path this project takes — is
# published as what it is: the download page and the release notes say it is not notarized and how to open it.
# Nothing is pushed or deployed here: commit the result, and Cloudflare Pages deploys it on the next push to main.
source "$(dirname "$0")/common.sh"
load_env
take_signing_flag "${1:-}" && shift || true

VERSION="${1:-$(marketing_version)}"
DIR="$(release_dir "$VERSION")"
SITE="$REPO_ROOT/landing-page"
DMG="$DIR/$APP_NAME-$VERSION.dmg"
ZIP="$DIR/$APP_NAME-$VERSION.zip"
NOTES="$SITE/release-notes/$VERSION.html"
DMG_SUM_FILE="$DIR/$APP_NAME-$VERSION.dmg.sha256"
ZIP_SUM_FILE="$DIR/$APP_NAME-$VERSION.zip.sha256"

[[ -f "$DMG" ]] || fail "$DMG not found. Build it first: scripts/release/release.sh"
[[ -f "$ZIP" ]] || fail "$ZIP not found. Build it first: scripts/release/release.sh"

# 1. Only what release.sh verified, byte for byte.
VERIFIED="$DIR/VERIFIED"
[[ -f "$VERIFIED" ]] || fail "$VERIFIED is missing: run scripts/release/release.sh, which records the artifacts only after verifying them."
for file in "$DMG" "$ZIP"; do
  sum="$(shasum -a 256 "$file" | awk '{print $1}')"
  grep -q -x "$sum  $(basename "$file")" "$VERIFIED" || fail "$(basename "$file") is not the file release.sh verified."
done

# 2. A final privacy policy.
PRIVACY="$SITE/privacy.html"
if grep -q -i "placeholder" "$PRIVACY"; then
  fail "landing-page/privacy.html still contains placeholder text."
fi
# A marker is a comment that starts with "OWNER-REVIEW:"; the file's own explanation may name them.
if grep -q "<!-- OWNER-REVIEW:" "$PRIVACY"; then
  fail "landing-page/privacy.html still has OWNER-REVIEW markers: review those parts, then remove the markers."
fi

# 3. The manual checks, recorded by a person.
QA="$REPO_ROOT/docs/qa/QA-$VERSION.md"
[[ -f "$QA" ]] || fail "docs/qa/QA-$VERSION.md is missing: record the manual checks first."
python3 - "$QA" <<'PY' || fail "docs/qa/QA-$VERSION.md does not allow publishing (see above)."
import re, sys
text = open(sys.argv[1], encoding="utf-8").read()

# What a person wrote under "Observed:" for each check, up to the next heading.
observed = {}
for match in re.finditer(r"^### (M\d+[a-z]?)\b.*?^Observed:(.*?)(?=^#{2,3} |\Z)", text, re.S | re.M):
    observed[match.group(1)] = match.group(2).strip()

problems = []
for line in text.splitlines():
    cells = [cell.strip() for cell in line.strip().strip("|").split("|")]
    if len(cells) < 4 or not re.fullmatch(r"M\d+[a-z]?", cells[0]):
        continue
    check, blocking, result = cells[0], cells[1].lower() == "yes", cells[-1]
    upper = result.upper()
    if upper.startswith("FAIL"):
        problems.append(f"{check}: FAIL")
    elif blocking and not upper.startswith("PASS"):
        # Blocking checks are safety-critical: they pass, or they stay blockers. They cannot be waived.
        problems.append(f"{check}: {result or 'no result'} (a blocking check must PASS)")
    elif blocking and not observed.get(check):
        problems.append(f"{check}: PASS without anything written under Observed")
for problem in problems:
    print("  " + problem, file=sys.stderr)
sys.exit(1 if problems else 0)
PY

# 4. Release notes for the site: prepared beforehand, or already on the page. Checked before anything is copied.
MARKER="<!-- New release notes: publish-site.sh inserts them below this line. -->"
grep -q -F "$MARKER" "$SITE/releases.html" || fail "landing-page/releases.html has lost its insertion marker: $MARKER"
if ! grep -q "data-version=\"$VERSION\"" "$SITE/releases.html"; then
  [[ -f "$NOTES" ]] || fail "landing-page/release-notes/$VERSION.html is missing: write the entry for releases.html first."
  grep -q "data-version=\"$VERSION\"" "$NOTES" || fail "landing-page/release-notes/$VERSION.html must carry data-version=\"$VERSION\"."
fi

if xcrun stapler validate "$DMG" >/dev/null 2>&1; then
  log "$(basename "$DMG") carries a stapled notarization ticket"
elif is_adhoc; then
  # Check that it really is the ad-hoc build the page describes, not a Developer ID build that missed notarization.
  STAGE="$(mktemp -d)"
  hdiutil attach -quiet -nobrowse -readonly -mountpoint "$STAGE" "$DMG"
  SIGNATURE="$(codesign -dv "$STAGE/$APP_NAME.app" 2>&1 || true)"
  hdiutil detach -quiet "$STAGE"
  echo "$SIGNATURE" | grep -q "Signature=adhoc" || fail "$(basename "$DMG") is not an ad-hoc build; notarize it instead."
  warn "Publishing an ad-hoc build: not notarized. The site tells people to choose Open Anyway."
else
  fail "$(basename "$DMG") is not notarized. Notarize it first (or publish an ad-hoc build with --adhoc)."
fi

DMG_SUM="$(shasum -a 256 "$DMG" | awk '{print $1}')"
# Decimal megabytes, as the Finder shows them.
DMG_SIZE="$(stat -f %z "$DMG" | LC_ALL=C awk '{ printf "%.1f MB", $1 / 1000000 }')"
ZIP_SUM="$(shasum -a 256 "$ZIP" | awk '{print $1}')"
printf '%s  %s\n' "$DMG_SUM" "$(basename "$DMG")" > "$DMG_SUM_FILE"
printf '%s  %s\n' "$ZIP_SUM" "$(basename "$ZIP")" > "$ZIP_SUM_FILE"

# Keep release binaries out of Git history. Cloudflare Pages points download links at these public release assets.
TAG="v$VERSION"
if gh release view "$TAG" --repo mcesari01/OriginLens >/dev/null 2>&1; then
  gh release upload "$TAG" --repo mcesari01/OriginLens --clobber \
    "$DMG" "$ZIP" "$DMG_SUM_FILE" "$ZIP_SUM_FILE"
else
  gh release create "$TAG" --repo mcesari01/OriginLens --title "$APP_NAME $VERSION" \
    --notes-file "$DIR/RELEASE_NOTES.md" "$DMG" "$ZIP" "$DMG_SUM_FILE" "$ZIP_SUM_FILE"
fi
DMG_URL="https://github.com/mcesari01/OriginLens/releases/download/$TAG/$APP_NAME-$VERSION.dmg"
ZIP_URL="https://github.com/mcesari01/OriginLens/releases/download/$TAG/$APP_NAME-$VERSION.zip"

SITE="$SITE" NOTES="$NOTES" VERSION="$VERSION" DMG_SUM="$DMG_SUM" ZIP_SUM="$ZIP_SUM" DMG_SIZE="$DMG_SIZE" \
DMG_URL="$DMG_URL" ZIP_URL="$ZIP_URL" \
APP_NAME="$APP_NAME" RELEASE_DATE="$(date +%Y-%m-%d)" python3 - <<'PY'
import html, json, os, re

site = os.environ["SITE"]
version = os.environ["VERSION"]
app = os.environ["APP_NAME"]
config_path = os.path.join(site, "config.json")
with open(config_path, encoding="utf-8") as handle:
    config = json.load(handle)
config.update({
    "latestVersion": version,
    "releaseDate": os.environ["RELEASE_DATE"],
    # Relative on purpose: the files sit next to the page, so the links survive a change of domain.
    "downloadURL": os.environ["DMG_URL"],
    "downloadZipURL": os.environ["ZIP_URL"],
    "downloadSize": os.environ["DMG_SIZE"],
    "checksum": os.environ["DMG_SUM"],
    "zipChecksum": os.environ["ZIP_SUM"],
    "downloadsPublished": True,
})
def fill(page):
    """Writes config.json's values into the page, where app.js would put them, for visitors without JavaScript."""
    def text(match):
        value = config.get(match.group(2))
        if not isinstance(value, str) or not value:
            return match.group(0)
        return match.group(1) + html.escape(value, quote=False)
    page = re.sub(r'(<[a-z]+\b[^>]*\bdata-config="(\w+)"[^>]*>)[^<]*', text, page)

    def link(match):
        tag = match.group(0)
        value = config.get(match.group(1))
        if not isinstance(value, str) or not value:
            return tag
        return re.sub(r'\bhref="[^"]*"', 'href="' + html.escape(value) + '"', tag)
    return re.sub(r'<a\b[^>]*\bdata-link="(\w+)"[^>]*>', link, page)

# Everything is prepared first and written at the end, so a problem leaves the site as it was.
pages = {}
for name in ("index.html", "releases.html"):
    with open(os.path.join(site, name), encoding="utf-8") as handle:
        page = fill(handle.read())
    if name == "releases.html" and f'data-version="{version}"' not in page:
        marker = "<!-- New release notes: publish-site.sh inserts them below this line. -->"
        if marker not in page:
            raise SystemExit("releases.html has lost its insertion marker")
        with open(os.environ["NOTES"], encoding="utf-8") as handle:
            entry = handle.read().strip().replace("{{RELEASE_DATE}}", os.environ["RELEASE_DATE"])
        if f'data-version="{version}"' not in entry:
            raise SystemExit("the release notes entry must carry data-version=\"" + version + "\"")
        indented = "\n".join(("    " + line) if line else "" for line in entry.splitlines())
        page = page.replace(marker, marker + "\n\n" + indented, 1)
    pages[name] = page

with open(config_path, "w", encoding="utf-8") as handle:
    json.dump(config, handle, indent=2, ensure_ascii=False)
    handle.write("\n")
for name, page in pages.items():
    with open(os.path.join(site, name), "w", encoding="utf-8") as handle:
        handle.write(page)
PY
if [[ -f "$NOTES" ]]; then
  rm "$NOTES"
fi

log "landing-page/config.json, index.html and releases.html now point at $VERSION"
log "SHA-256 dmg: $DMG_SUM"
log "SHA-256 zip: $ZIP_SUM"
log "Release assets uploaded to GitHub Releases. Next: build and inspect landing-page/dist, then commit the site changes."
