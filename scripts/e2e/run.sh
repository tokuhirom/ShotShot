#!/bin/bash
# Local end-to-end test of the real capture paths (region, window, recording, scroll capture
# in both modes).
#
# Needs Screen Recording permission for the e2e build of ShotShot, so it cannot run in CI.
# Run scripts/e2e/setup-signing.sh once first so that permission survives rebuilds.
#
# Usage: scripts/e2e/run.sh [--no-build] [--selftest]
#   --no-build     reuse the last e2e build
#   --selftest     only test the checker on generated images (no app, no permission needed)
#
# Outputs, logs and checker reports go to ~/Pictures/ShotShot-e2e/<timestamp>/ (override the
# parent directory with SHOTSHOT_E2E_OUT; it must be writable by the sandboxed app).
#
# It builds the Debug app into build/DerivedData-e2e (never the shared DerivedData), opens a
# fixture window with a known pattern, drives the app through shotshot-debug:// automation
# URLs (Debug builds only, see shotshot/App/AutomationRequest.swift), and checks the files.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
WORK="$ROOT/build/e2e"
DERIVED_DATA="$ROOT/build/DerivedData-e2e"
APP="$DERIVED_DATA/Build/Products/Debug/ShotShot.app"
APP_BINARY="$APP/Contents/MacOS/ShotShot"
SIGN_IDENTITY="ShotShot Local Dev"
# The app is sandboxed: it can write to ~/Pictures (its entitlement) but not to the repo.
OUT="${SHOTSHOT_E2E_OUT:-$HOME/Pictures/ShotShot-e2e}/$(date +%Y%m%d_%H%M%S)"

BUILD=1
SELFTEST_ONLY=0
for arg in "$@"; do
    case "$arg" in
        --no-build) BUILD=0 ;;
        --selftest) SELFTEST_ONLY=1 ;;
        *) echo "Unknown option: $arg"; exit 2 ;;
    esac
done

mkdir -p "$WORK"
if [ "$SELFTEST_ONLY" -eq 1 ]; then
    OUT="$WORK/selftest-$(date +%Y%m%d_%H%M%S)"
fi
if [[ "$OUT" == *[^A-Za-z0-9/._-]* ]]; then
    echo "The output directory must not contain spaces or special characters (it goes into URLs): $OUT"
    exit 1
fi
mkdir -p "$OUT"

FIXTURE_PID=""
APP_PID=""
cleanup() {
    [ -n "$FIXTURE_PID" ] && kill "$FIXTURE_PID" 2>/dev/null
    # Quit only the copy this script started.
    [ -n "$APP_PID" ] && kill "$APP_PID" 2>/dev/null
}
trap cleanup EXIT

# --- Results table ------------------------------------------------------------

NAMES=()
STATUSES=()
DETAILS=()
record() {  # name status detail
    NAMES+=("$1"); STATUSES+=("$2"); DETAILS+=("$3")
    printf '  %-30s %s  %s\n' "$1" "$2" "$3"
}

summary() {
    echo
    echo "=== Summary ($OUT) ==="
    local failed=0 i
    for i in "${!NAMES[@]}"; do
        printf '%-30s %s  %s\n' "${NAMES[$i]}" "${STATUSES[$i]}" "${DETAILS[$i]}"
        case "${STATUSES[$i]}" in PASS|SKIP) ;; *) failed=$((failed + 1)) ;; esac
    done
    echo
    if [ "$failed" -eq 0 ]; then
        echo "All ${#NAMES[@]} checks passed."
        exit 0
    fi
    echo "$failed of ${#NAMES[@]} checks failed."
    exit 1
}

# --- Tools: fixture and checker ------------------------------------------------

compile() {  # source binary
    if [ ! -x "$2" ] || [ "$1" -nt "$2" ]; then
        echo "Compiling $(basename "$1")..."
        swiftc -O -o "$2" "$1" || { echo "Failed to compile $1"; exit 1; }
    fi
}
compile "$SCRIPT_DIR/Fixture.swift" "$WORK/fixture"
compile "$SCRIPT_DIR/Check.swift" "$WORK/check"
compile "$SCRIPT_DIR/ScrollEvents.swift" "$WORK/scroll-events"

# Checks a checker invocation; logs go to $OUT/<name>.check.log.
run_check() {  # name checker-args...
    local name="$1"; shift
    local log="$OUT/$name.check.log"
    if "$WORK/check" "$@" > "$log" 2>&1; then
        return 0
    fi
    sed 's/^/      /' "$log"
    return 1
}

echo "=== Checker self-test (generated images) ==="
SELF="$OUT/selftest"
"$WORK/fixture" --render-selftest "$SELF" > /dev/null
selftest() {  # name expect(pass|fail) checker-args...
    local name="$1" expect="$2"; shift 2
    if "$WORK/check" "$@" > "$SELF/$name.log" 2>&1; then actual=pass; else actual=fail; fi
    if [ "$actual" = "$expect" ]; then
        record "selftest-$name" PASS "checker says $actual as expected"
    else
        sed 's/^/      /' "$SELF/$name.log"
        record "selftest-$name" FAIL "checker says $actual, expected $expect"
    fi
}
selftest region-png pass region "$SELF/fixture.json" "$SELF/region.png"
selftest region-jpeg pass region "$SELF/fixture.json" "$SELF/region.jpg"
selftest region-heic pass region "$SELF/fixture.json" "$SELF/region.heic"
selftest region-wrong-size fail region "$SELF/fixture.json" "$SELF/window.png"
selftest window-png pass window "$SELF/fixture.json" "$SELF/window.png" 0
selftest window-jpeg pass window "$SELF/fixture.json" "$SELF/window.jpg" 0
selftest window-not-shadowed fail window "$SELF/fixture.json" "$SELF/window.png" 1
selftest scroll pass scroll "$SELF/fixture.json" "$SELF/scroll.png"
selftest scroll-broken-stitch fail scroll "$SELF/fixture.json" "$SELF/scroll-broken.png"
selftest scroll-not-scrolled fail scroll "$SELF/fixture.json" "$SELF/region.png"
selftest video pass video "$SELF/fixture.json" "$SELF/video.mp4"
selftest gif pass gif "$SELF/video.gif"

if [ "$SELFTEST_ONLY" -eq 1 ]; then
    summary
fi

# --- Build ----------------------------------------------------------------------

# Refuse to run next to another Debug ShotShot (e.g. one started from Xcode or
# scripts/run.sh): it shares the bundle ID and URL scheme, so it could receive the URLs.
OTHERS=$(ps -axo pid=,command= | grep '/Debug/ShotShot.app/Contents/MacOS/ShotShot' | grep -v grep | grep -vF "$APP_BINARY" || true)
if [ -n "$OTHERS" ]; then
    echo "Another Debug ShotShot is running; quit it first:"
    echo "$OTHERS"
    exit 1
fi
# A copy left over from an interrupted run of this script.
pkill -f "$APP_BINARY" 2>/dev/null && sleep 1

if [ "$BUILD" -eq 1 ]; then
    if security find-identity -v -p codesigning 2>/dev/null | grep -q "\"$SIGN_IDENTITY\""; then
        echo "=== Building (signed with \"$SIGN_IDENTITY\") ==="
        # No hardened runtime, as in ad-hoc local builds: its library validation would refuse to
        # load ShotShot.debug.dylib, which is signed by a certificate without a Team ID.
        SIGN_ARGS=(CODE_SIGN_IDENTITY="$SIGN_IDENTITY" CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM=
                   PROVISIONING_PROFILE_SPECIFIER= ENABLE_HARDENED_RUNTIME=NO)
    else
        echo "=== Building (ad-hoc signed) ==="
        echo "WARNING: no \"$SIGN_IDENTITY\" code signing identity. Ad-hoc signatures change on every"
        echo "         build, so Screen Recording must be granted again after each build."
        echo "         Run scripts/e2e/setup-signing.sh once to avoid that."
        SIGN_ARGS=(CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM=)
    fi
    if ! xcodebuild build -project "$ROOT/shotshot.xcodeproj" -scheme shotshot -configuration Debug \
        -derivedDataPath "$DERIVED_DATA" ONLY_ACTIVE_ARCH=YES "${SIGN_ARGS[@]}" > "$OUT/build.log" 2>&1; then
        grep -E "error:" "$OUT/build.log" | head -20
        echo "Build failed, see $OUT/build.log"
        exit 1
    fi
fi
[ -x "$APP_BINARY" ] || { echo "No e2e build at $APP (run without --no-build)"; exit 1; }
codesign -dv "$APP" 2>&1 | grep -E "^(Authority|Signature)=" | sed 's/^/  /'

# --- Launch the fixture and the app --------------------------------------------

echo "=== Launching the fixture and ShotShot ==="
"$WORK/fixture" > "$OUT/fixture.out" 2>&1 &
FIXTURE_PID=$!
for _ in $(seq 50); do
    [ -s "$OUT/fixture.out" ] && break
    sleep 0.2
done
head -1 "$OUT/fixture.out" > "$OUT/fixture.json"
jsonval() { plutil -extract "$1" raw -o - "$OUT/fixture.json"; }
if ! WINDOW_ID=$(jsonval windowID 2>/dev/null); then
    echo "The fixture did not report its geometry:"; cat "$OUT/fixture.out"; exit 1
fi
rect() { echo "$(jsonval "$1.x"),$(jsonval "$1.y"),$(jsonval "$1.w"),$(jsonval "$1.h")"; }
CONTENT_RECT=$(rect content)
SCROLL_RECT=$(rect scroll)
DISPLAY_ID=$(jsonval displayID)
echo "  fixture window $WINDOW_ID, content $CONTENT_RECT, scroll view $SCROLL_RECT, display $DISPLAY_ID"

open -g --stdout "$OUT/app.log" --stderr "$OUT/app.log" -a "$APP"
for _ in $(seq 75); do
    APP_PID=$(pgrep -f "$APP_BINARY" | head -1)
    [ -n "$APP_PID" ] && break
    sleep 0.2
done
[ -n "$APP_PID" ] || { echo "ShotShot did not start"; exit 1; }
sleep 2  # applicationDidFinishLaunching
# Bring the fixture to the front (SIGUSR2 also scrolls it back to the top).
kill -USR2 "$FIXTURE_PID"
sleep 0.5

# --- Test cases -------------------------------------------------------------------

PERMISSION_HINT_SHOWN=0
# Sends an automation URL to the e2e app without bringing it to the front.
send() {  # url out
    rm -f "$2" "$2.result.json"
    open -g -a "$APP" "$1"
}

# Waits for <out>.result.json. Returns 0 if the app reports ok; records a failure otherwise.
wait_result() {  # name timeout out
    local name="$1" timeout="$2" out="$3"
    local result="$out.result.json"
    local waited=0
    while [ ! -f "$result" ]; do
        sleep 0.25
        waited=$((waited + 1))
        if [ "$waited" -ge $((timeout * 4)) ]; then
            record "$name" FAIL "no result after ${timeout}s (see $OUT/app.log)"
            return 1
        fi
    done
    if [ "$(plutil -extract ok raw -o - "$result")" != "true" ]; then
        local error
        error=$(plutil -extract error raw -o - "$result" 2>/dev/null)
        record "$name" FAIL "app error: $error"
        if [ "$PERMISSION_HINT_SHOWN" -eq 0 ] && echo "$error" | grep -qi "permission\|declined\|not authorized\|TCC"; then
            PERMISSION_HINT_SHOWN=1
            echo "      Grant Screen Recording to $APP in System Settings > Privacy & Security >"
            echo "      Screen & System Audio Recording, then run again with --no-build."
        fi
        return 1
    fi
    return 0
}

fire() {  # name timeout url out
    send "$3" "$4"
    wait_result "$1" "$2" "$4"
}

# capture → check, recording the outcome.
image_case() {  # name timeout url out checker-args...
    local name="$1" timeout="$2" url="$3" out="$4"; shift 4
    fire "$name" "$timeout" "$url" "$out" || return
    if run_check "$name" "$@"; then
        record "$name" PASS "$(basename "$out") $(plutil -extract pixelWidth raw -o - "$out.result.json")x$(plutil -extract pixelHeight raw -o - "$out.result.json")"
    else
        record "$name" FAIL "checker failed, see $OUT/$name.check.log"
    fi
}

URL_BASE="shotshot-debug://"
DISPLAY_ARG="display=$DISPLAY_ID"

echo "=== Region capture ==="
for ext in png jpg heic; do
    out="$OUT/region.$ext"
    image_case "region-$ext" 15 "${URL_BASE}capture?rect=$CONTENT_RECT&$DISPLAY_ARG&out=$out" "$out" \
        region "$OUT/fixture.json" "$out"
done

echo "=== Window capture ==="
out="$OUT/window-noshadow.png"
image_case window-noshadow-png 15 "${URL_BASE}capture?window=$WINDOW_ID&shadow=0&$DISPLAY_ARG&out=$out" "$out" \
    window "$OUT/fixture.json" "$out" 0
out="$OUT/window-shadow.png"
image_case window-shadow-png 15 "${URL_BASE}capture?window=$WINDOW_ID&shadow=1&$DISPLAY_ARG&out=$out" "$out" \
    window "$OUT/fixture.json" "$out" 1
out="$OUT/window-noshadow.jpg"
image_case window-noshadow-jpeg 15 "${URL_BASE}capture?window=$WINDOW_ID&shadow=0&$DISPLAY_ARG&out=$out" "$out" \
    window "$OUT/fixture.json" "$out" 0

echo "=== Recording ==="
out="$OUT/recording.mp4"
gif="$OUT/recording.gif"
rm -f "$gif"
if fire recording 40 "${URL_BASE}record?rect=$CONTENT_RECT&duration=3&$DISPLAY_ARG&out=$out&gif=$gif" "$out"; then
    if run_check recording-mp4 video "$OUT/fixture.json" "$out"; then
        record recording-mp4 PASS "$(basename "$out")"
    else
        record recording-mp4 FAIL "checker failed, see $OUT/recording-mp4.check.log"
    fi
    if run_check recording-gif gif "$gif"; then
        record recording-gif PASS "$(basename "$gif")"
    else
        record recording-gif FAIL "checker failed, see $OUT/recording-gif.check.log"
    fi
fi

# Checks a finished scroll capture against the fixture's rows.
check_scroll() {  # name out
    local name="$1" out="$2"
    wait_result "$name" 30 "$out" || return
    local frames
    frames=$(plutil -extract scrollFrames raw -o - "$out.result.json")
    if [ "$(plutil -extract scrollIncomplete raw -o - "$out.result.json" 2>/dev/null)" = "true" ]; then
        record "$name" FAIL "$frames frames; the app lost the position on the page"
    elif run_check "$name" scroll "$OUT/fixture.json" "$out"; then
        record "$name" PASS "$frames frames stitched"
    else
        record "$name" FAIL "$frames frames; checker failed, see $OUT/$name.check.log"
    fi
}

# Scroll capture while the fixture scrolls itself, 80 pt every 0.4 s for about 5 s.
scroll_case() {  # name url-suffix
    local name="$1" out="$OUT/$1.png"
    kill -USR2 "$FIXTURE_PID"  # back to the top, in front
    sleep 0.5
    # Finish well after the fixture stops.
    send "${URL_BASE}scroll-capture?rect=$SCROLL_RECT&duration=9&$DISPLAY_ARG&out=$out$2" "$out"
    sleep 1.5  # initial capture
    kill -USR1 "$FIXTURE_PID"
    check_scroll "$name" "$out"
}

# Scroll capture while the fixture is scrolled by scroll-wheel events posted through the window
# server at the center of its scroll view, as a trackpad would. This catches anything over the
# selection (such as ShotShot's own overlay) swallowing the events. It moves the mouse pointer.
scroll_events_case() {  # name url-suffix duration "steps points-per-step seconds"...
    local name="$1" suffix="$2" duration="$3" out="$OUT/$1.png" center_x center_y status=0 gesture
    shift 3
    kill -USR2 "$FIXTURE_PID"
    sleep 0.5
    center_x=$(echo "$(jsonval scroll.x) + $(jsonval scroll.w) / 2" | bc -l)
    center_y=$(echo "$(jsonval scroll.y) + $(jsonval scroll.h) / 2" | bc -l)
    send "${URL_BASE}scroll-capture?rect=$SCROLL_RECT&duration=$duration&$DISPLAY_ARG&out=$out$suffix" "$out"
    sleep 1.5  # initial capture and the overlay
    for gesture in "$@"; do
        # shellcheck disable=SC2086  # a gesture is three arguments
        "$WORK/scroll-events" "$center_x" "$center_y" $gesture >> "$OUT/$name.log" 2>&1
        status=$?
        [ "$status" -eq 0 ] || break
    done
    if [ "$status" -eq 2 ]; then
        record "$name" SKIP "posting scroll events needs Accessibility permission for this terminal"
        for _ in $(seq 120); do [ -f "$out.result.json" ] && break; sleep 0.25; done  # let the capture end
    elif [ "$status" -ne 0 ]; then
        record "$name" FAIL "scroll-events failed ($status), see $OUT/$name.log"
    else
        check_scroll "$name" "$out"
    fi
}

echo "=== Scroll capture ==="
scroll_case scroll-capture ""
scroll_case scroll-tracking "&mode=tracking"

echo "=== Scroll capture with real scroll events ==="
scroll_events_case scroll-capture-events "" 10 "14 80 0.4"
scroll_events_case scroll-tracking-events "&mode=tracking" 10 "14 80 0.4"
# Steps far below a tenth of the height, with a stretch back up in between.
scroll_events_case scroll-tracking-slow "&mode=tracking" 16 "50 12 0.02" "15 -12 0.02" "60 12 0.02"

echo "=== Scroll capture with auto-scroll ==="
# ShotShot scrolls the fixture itself with posted scroll-wheel events until the end of the page
# (the fixture does not scroll on its own here). It moves the mouse pointer, and needs the
# Accessibility permission for the e2e build of ShotShot itself (not for the terminal).
kill -USR2 "$FIXTURE_PID"  # back to the top, in front
sleep 0.5
out="$OUT/scroll-auto.png"
send "${URL_BASE}scroll-capture?mode=auto&rect=$SCROLL_RECT&duration=40&$DISPLAY_ARG&out=$out" "$out"
for _ in $(seq 240); do [ -f "$out.result.json" ] && break; sleep 0.25; done
if [ -f "$out.result.json" ] && plutil -extract error raw -o - "$out.result.json" 2>/dev/null | grep -q "^post-event-access-denied"; then
    record scroll-capture-auto SKIP "posting scroll events needs Accessibility permission for $APP"
else
    check_scroll scroll-capture-auto "$out"
fi

echo "=== Own windows are excluded ==="
kill -USR2 "$FIXTURE_PID"
sleep 0.5
# The Settings window opens centered on the screen, over the fixture.
open -a "$APP" "${URL_BASE}settings"
sleep 1.5
if run_check settings-overlaps overlap "$OUT/fixture.json" "$APP_PID"; then
    record settings-overlaps PASS "the Settings window covers part of the fixture"
    out="$OUT/region-under-settings.png"
    image_case region-under-settings 15 "${URL_BASE}capture?rect=$CONTENT_RECT&$DISPLAY_ARG&out=$out" "$out" \
        region "$OUT/fixture.json" "$out"
else
    record settings-overlaps FAIL "the Settings window does not cover the fixture; exclusion not tested"
fi

summary
