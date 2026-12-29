#!/bin/bash
# Share of the watchdog budget each heavy step uses, with worst-case data (about 5 minutes).
#   scripts/watchdog.sh [device] [steps]
# device: default fr255s, which with fr255 has the smallest budget. steps: a regular expression for
# the steps to measure, e.g. "START|save" (about 5 seconds each).
# The unit-test runner does not enforce the watchdog, a normal app run in the simulator does. The
# script builds a throwaway copy of the app with scripts/watchdog/Probe.mc in it: every step runs
# in a callback of its own, then a counting loop uses up the rest of the budget, so the app stops
# on purpose after each measurement and is started again for the next one.
# Exit 0 only when no step is above LIMIT percent (default 75). Restarts the simulator.
set -u
cd "$(dirname "$0")/.."
ROOT="$PWD"
SDK="${CIQ_SDK:-$HOME/Library/Application Support/Garmin/ConnectIQ/Sdks/connectiq-sdk-mac-9.2.0-2026-06-09-92a1605b2}"
KEY="${CIQ_KEY:-$HOME/.garmin-keys/NextSetDeveloperKey.der}"
DEVICE="${1:-fr255s}"
LIMIT="${LIMIT:-75}"
export PATH="$SDK/bin:$PATH"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

python3 scripts/watchdog/probe.py build "$ROOT" "$WORK" "${2:-}" || exit 1
( cd "$WORK" && monkeyc -f monkey.jungle -d "$DEVICE" -o probe.prg -y "$KEY" ) > "$WORK/build.log" 2>&1
grep -q "BUILD SUCCESSFUL" "$WORK/build.log" || { grep ERROR "$WORK/build.log" | head -20; echo "probe build failed" >&2; exit 1; }

pkill -f "ConnectIQ.app/Contents/MacOS/simulator" 2>/dev/null
pkill -f MonkeyDoDeux 2>/dev/null
sleep 2
open "$SDK/bin/ConnectIQ.app"
sleep 8
for ((run = 0; run < 60; run++)); do
    monkeydo "$WORK/probe.prg" "$DEVICE" > "$WORK/run" 2>&1 &
    PID=$!
    for ((i = 0; i < 75; i++)); do
        grep -q "ALL DONE\|Encountered an app crash" "$WORK/run" && break
        sleep 0.2
    done
    pkill -P "$PID" 2>/dev/null
    kill "$PID" 2>/dev/null
    wait "$PID" 2>/dev/null
    { echo "--- run $run"; cat "$WORK/run"; } >> "$WORK/log"
    grep -q "ALL DONE" "$WORK/run" && break
done
pkill -f "ConnectIQ.app/Contents/MacOS/simulator" 2>/dev/null
echo "$DEVICE, limit $LIMIT %"
python3 scripts/watchdog/probe.py report "$WORK/log" "$LIMIT"
