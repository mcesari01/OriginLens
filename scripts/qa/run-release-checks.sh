#!/usr/bin/env bash
# Runs the manual checks of docs/qa/QA-<version>.md that a test can run — M3, M4 and M6, then M5 (only with Full
# Disk Access on), M7 and M8 (only when History holds nothing but these checks' own cleanups) — against the Release
# build installed in /Applications: the real app, the real Trash, real files (only the QA test data). Install the
# build to check first, quit OriginLens, keep the screen unlocked and do not touch mouse or keyboard while it runs.
#
# Usage: scripts/qa/run-release-checks.sh [test]   — for example testPutBackWithFullDiskAccessDuplicatesAndDeletingSavedData
# Prints what the checks observed; the full result is in build/qa/ReleaseChecks.xcresult.
set -euo pipefail
cd "$(dirname "$0")/../.."

EXCHANGE="$HOME/Library/Containers/com.csrworks.OriginLens.UITests.xctrunner/Data/QAHelper"
mkdir -p "$EXCHANGE" build/qa
scripts/qa/release-checks-helper.sh &
HELPER=$!
trap 'touch "$EXCHANGE/stop"; wait "$HELPER" 2>/dev/null || true' EXIT

rm -rf build/qa/ReleaseChecks.xcresult
STATUS=0
TEST_RUNNER_ORIGINLENS_RELEASE_QA=1 xcodebuild test \
  -project OriginLens.xcodeproj -scheme OriginLens -destination 'platform=macOS' \
  -derivedDataPath build/DerivedData -resultBundlePath build/qa/ReleaseChecks.xcresult \
  -only-testing:"OriginLensUITests/ReleaseBuildManualChecks${1:+/$1}" > build/qa/ReleaseChecks.log 2>&1 || STATUS=$?

grep -E "Test Case .*(passed|failed)|error: -" build/qa/ReleaseChecks.log | sed 's/^.*ReleaseBuildManualChecks //' || true
rm -rf build/qa/attachments
xcrun xcresulttool export attachments --path build/qa/ReleaseChecks.xcresult --output-path build/qa/attachments >/dev/null 2>&1 || true
for observations in $(grep -l "^Build: " build/qa/attachments/*.txt 2>/dev/null || true); do
  echo "--- observations"
  cat "$observations"
  echo
done
exit "$STATUS"
