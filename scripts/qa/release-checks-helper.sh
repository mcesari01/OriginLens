#!/usr/bin/env bash
# File work for ReleaseBuildManualChecks (App/OriginLensUITests). The UI-test runner is sandboxed and cannot reach
# the real home folder, so the test leaves requests in the runner's own home folder and this script answers them:
# it creates and removes the QA test data, changes files during a check, and reports what is on disk.
#
# It touches only ~/Library/Caches/com.example.originlens-qa and ~/OriginLensQA. Started and stopped by
# scripts/qa/run-release-checks.sh; it also stops by itself after 20 minutes.
set -uo pipefail

EXCHANGE="$HOME/Library/Containers/com.csrworks.OriginLens.UITests.xctrunner/Data/QAHelper"
CACHE="$HOME/Library/Caches/com.example.originlens-qa"
QA="$HOME/OriginLensQA"
SKIPS="$QA/Skips"
DUPLICATES="$QA/Duplicates"

random_file() { dd if=/dev/urandom of="$1" bs=1m count="$2" 2>/dev/null; }

remove_data() {
  [[ -e "$SKIPS/locked.bin" ]] && chflags nouchg "$SKIPS/locked.bin"
  rm -rf "$CACHE" "$QA"
}

make_data() {
  remove_data
  mkdir -p "$CACHE" "$SKIPS/Fake.app/Contents" "$DUPLICATES"
  for index in 1 2 3; do random_file "$CACHE/blob-$index.cache" 20; done
  random_file "$SKIPS/Fake.app/Contents/payload" 2
  for name in locked changed deleted; do random_file "$SKIPS/$name.bin" 2; done
  # Two identical files and one of the same size that differs (M7). The original is the older copy.
  random_file "$DUPLICATES/original.bin" 12
  cp "$DUPLICATES/original.bin" "$DUPLICATES/copy.bin"
  random_file "$DUPLICATES/same-size-different.bin" 12
  touch -t 202401010000 "$DUPLICATES/original.bin"
}

# The changes M6 makes after the review is shown and before the cleanup is confirmed.
change_files() {
  chflags uchg "$SKIPS/locked.bin"
  rm -f "$SKIPS/changed.bin" && random_file "$SKIPS/changed.bin" 2
  rm -f "$SKIPS/deleted.bin"
}

state() {
  echo "cache=$([[ -d "$CACHE" ]] && echo present || echo absent)"
  echo "cacheFiles=$(ls "$CACHE" 2>/dev/null | tr '\n' ',')"
  for name in locked.bin changed.bin deleted.bin Fake.app; do
    echo "$name=$([[ -e "$SKIPS/$name" ]] && echo present || echo absent)"
  done
  echo "lockedFlag=$(ls -lO "$SKIPS/locked.bin" 2>/dev/null | awk '{print $5}')"
  echo "duplicates=$(ls "$DUPLICATES" 2>/dev/null | tr '\n' ',')"
}

mkdir -p "$EXCHANGE"
rm -f "$EXCHANGE"/request-* "$EXCHANGE"/done-*
deadline=$((SECONDS + 1200))
while (( SECONDS < deadline )); do
  for request in "$EXCHANGE"/request-*; do
    [[ -e "$request" ]] || continue
    name="$(basename "$request")"
    rest="${name#request-}"
    id="${rest%%-*}"
    action="${rest#*-}"
    case "$action" in
      setup) make_data ;;
      change) change_files ;;
      cleanup) remove_data ;;
      state) ;;
      *) echo "unknown request: $action" >&2 ;;
    esac
    state > "$EXCHANGE/done-$id.partial" && mv "$EXCHANGE/done-$id.partial" "$EXCHANGE/done-$id"
    rm -f "$request"
  done
  [[ -e "$EXCHANGE/stop" ]] && { rm -f "$EXCHANGE/stop"; exit 0; }
  sleep 0.2
done
