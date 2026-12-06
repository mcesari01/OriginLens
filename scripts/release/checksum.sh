#!/usr/bin/env bash
# Writes SHA-256 checksums next to each artifact (FILE.sha256) and prints them.
# Usage: scripts/release/checksum.sh file [file...]
source "$(dirname "$0")/common.sh"
(( $# > 0 )) || fail "Usage: checksum.sh file [file...]"
for file in "$@"; do
  [[ -f "$file" ]] || fail "$file not found"
  (cd "$(dirname "$file")" && shasum -a 256 "$(basename "$file")" | tee "$(basename "$file").sha256")
done
