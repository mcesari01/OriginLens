#!/usr/bin/env bash
# Assembles the public site into dist/. This is the Cloudflare Pages build command.
#
# Only what is listed here is deployed: no sources, no git history, no configuration files, no scripts.
# Run it locally the same way to see exactly what would be published.
set -euo pipefail
cd "$(dirname "$0")"

OUTPUT="dist"
rm -rf "$OUTPUT"
mkdir -p "$OUTPUT"

# The site itself.
for item in index.html releases.html privacy.html contact.html 404.html styles.css app.js config.json _headers assets; do
  [[ -e "$item" ]] || { echo "missing: $item" >&2; exit 1; }
  cp -R "$item" "$OUTPUT/"
done

# Never publish placeholder text: not a placeholder privacy policy, not an unfilled value that visitors without
# JavaScript would see.
if grep -q -i "placeholder" privacy.html; then
  echo "error: privacy.html still contains placeholder text" >&2
  exit 1
fi
if grep -l "REPLACE_WITH" ./*.html; then
  echo "error: the pages above still contain REPLACE_WITH placeholders" >&2
  exit 1
fi
# Parts of the privacy policy that its owner still has to confirm. publish-site.sh refuses to publish a release
# while any is left; a deploy of the site only reports them.
if grep -q "<!-- OWNER-REVIEW:" privacy.html; then
  echo "warning: privacy.html has parts awaiting the owner's review (OWNER-REVIEW markers)" >&2
fi

# Release files live as GitHub Release assets, outside the source history. /download points at the current DMG.
DMG_PATH="$(sed -n 's/^[[:space:]]*"downloadURL":[[:space:]]*"\([^"]*\)".*/\1/p' config.json)"
LATEST="/#download"
if grep -q '"downloadsPublished":[[:space:]]*true' config.json; then
  if [[ "$DMG_PATH" =~ ^https://github\.com/[A-Za-z0-9._-]+/[A-Za-z0-9._-]+/releases/download/[^[:space:]]+\.dmg$ ]]; then
    LATEST="$DMG_PATH"
  elif [[ "$DMG_PATH" =~ ^downloads/[A-Za-z0-9._-]+\.dmg$ ]] && [[ -f "$OUTPUT/$DMG_PATH" ]]; then
    LATEST="/$DMG_PATH"
  fi
fi
printf '# Written by build.sh from config.json.\n/download %s 302\n/download/ %s 302\n' "$LATEST" "$LATEST" > "$OUTPUT/_redirects"
echo "/download leads to $LATEST"

# A deployed site must never carry keys, certificates or local configuration.
if find "$OUTPUT" -type f \( -name "*.p12" -o -name "*.cer" -o -name "*.key" -o -name "*.pem" -o -name "AuthKey_*.p8" -o -name "*.env" -o -name "*.xcconfig" \) | grep -q .; then
  echo "error: the build output contains credentials or local configuration" >&2
  exit 1
fi

echo "Built $OUTPUT with $(find "$OUTPUT" -type f | wc -l | tr -d ' ') files."
