#!/bin/bash
# Runs the XCUITest suite (shotshotUITests) locally. Not part of CI; run it before a release.
#
# It drives the mouse and keyboard for about a minute: don't use the computer meanwhile.
# macOS asks to enable Automation Mode (authentication required) on the first run.
#
# Usage: scripts/ui-test.sh [extra xcodebuild arguments, e.g. -only-testing:shotshotUITests/EditorInteractionUITests]

set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DERIVED_DATA="$ROOT/build/DerivedData-uitest"
RESULT="$ROOT/build/ui-test-results.xcresult"

# XCUITest quits any running app with the same bundle ID before launching its own copy.
if RUNNING=$(pgrep -fl "/Debug/ShotShot.app/Contents/MacOS/ShotShot"); then
    echo "A Debug ShotShot is running; quit it first (the UI tests would quit it):"
    echo "$RUNNING"
    exit 1
fi

echo "=== UI tests: the mouse and keyboard will be driven for about a minute ==="
rm -rf "$RESULT"
xcodebuild test \
    -project "$ROOT/shotshot.xcodeproj" \
    -scheme shotshotUITests \
    -configuration Debug \
    -derivedDataPath "$DERIVED_DATA" \
    -resultBundlePath "$RESULT" \
    CODE_SIGN_IDENTITY="-" \
    CODE_SIGN_STYLE=Manual \
    DEVELOPMENT_TEAM="" \
    "$@" 2>&1 | tee "$ROOT/build/ui-test.log" | grep -E "^Test Case .*(passed|failed)|error:|\*\* TEST"
STATUS=${PIPESTATUS[0]}

if [ "$STATUS" -ne 0 ]; then
    echo "UI tests failed. Log: build/ui-test.log, results: build/ui-test-results.xcresult"
fi
exit "$STATUS"
