#!/bin/bash
set -e

# Usage: ./run.sh
# Debug scroll capture: SHOTSHOT_SCROLL_DEBUG=1 ./run.sh

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
LOGS_DIR="$PROJECT_DIR/logs"
CRASH_LOGS_DIR=~/Library/Logs/DiagnosticReports

# Create the logs directory
mkdir -p "$LOGS_DIR"

# Log file name (with timestamp)
TIMESTAMP=$(date +"%Y%m%d_%H%M%S")
LOG_FILE="$LOGS_DIR/shotshot_$TIMESTAMP.log"

# Find the latest build
APP_PATH=$(find ~/Library/Developer/Xcode/DerivedData -name "ShotShot.app" -path "*shotshot*Debug*" -type d 2>/dev/null | head -1)

if [ -z "$APP_PATH" ]; then
    echo "ShotShot.app not found. Building first..."
    "$SCRIPT_DIR/build.sh" debug
    APP_PATH=$(find ~/Library/Developer/Xcode/DerivedData -name "ShotShot.app" -path "*shotshot*Debug*" -type d 2>/dev/null | head -1)
fi

if [ -z "$APP_PATH" ]; then
    echo "Error: Could not find or build ShotShot.app"
    exit 1
fi

echo "Running: $APP_PATH"
echo "Log file: $LOG_FILE"

# Check for scroll capture debug mode
if [ "$SHOTSHOT_SCROLL_DEBUG" = "1" ]; then
    echo "Scroll capture debug mode: ENABLED"
    echo "Debug images will be saved to: \$TMPDIR/ShotShot_Debug/"
fi

echo "---"

# Record the latest crash log before launch
BEFORE_CRASH=$(ls -t "$CRASH_LOGS_DIR" 2>/dev/null | grep -i shotshot | head -1)

# Refuse to start a second copy: `open` would just activate the running one,
# without the log redirection below.
if pgrep -f "$APP_PATH/Contents/MacOS/ShotShot" >/dev/null; then
    echo "Error: this ShotShot build is already running. Quit it first."
    exit 1
fi

# Launch through LaunchServices (`open`) rather than running the binary as a child of
# this shell. macOS then treats ShotShot as its own app: Screen Recording and other
# permissions are checked against ShotShot Debug, not the terminal, as in real use.
# stdout/stderr (NSLog) go to the log file, which is followed on the console.
: > "$LOG_FILE"
tail -f "$LOG_FILE" &
TAIL_PID=$!
trap 'kill $TAIL_PID 2>/dev/null' EXIT

# -W waits until the app quits. Interrupting this script (Ctrl-C) leaves the app running.
open -W \
    --stdout "$LOG_FILE" \
    --stderr "$LOG_FILE" \
    --env "SHOTSHOT_SCROLL_DEBUG=$SHOTSHOT_SCROLL_DEBUG" \
    "$APP_PATH"

sleep 0.5  # Let tail print the last lines

# Check whether the app crashed (`open` does not report the app's exit code,
# so look for a new crash log instead)
sleep 1  # Wait briefly for a crash log to be written
AFTER_CRASH=$(ls -t "$CRASH_LOGS_DIR" 2>/dev/null | grep -i shotshot | head -1)

if [ "$AFTER_CRASH" != "$BEFORE_CRASH" ] && [ -n "$AFTER_CRASH" ]; then
    CRASH_FILE="$CRASH_LOGS_DIR/$AFTER_CRASH"
    echo ""
    echo "=== App crashed. Crash log: $CRASH_FILE ==="
    echo ""
    # Show only the summary part of the crash log
    head -100 "$CRASH_FILE"
    echo ""
    echo "=== Full crash log: $CRASH_FILE ==="
    exit 1
fi
