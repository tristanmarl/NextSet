#!/bin/bash
# Checks that every heavy step stays below LIMIT percent of the watchdog budget, with worst-case data.
#   scripts/watchdog.sh [--exact] [device] [steps]
# Quick by default: all steps run in one go, each followed by a loop that uses up the rest above the
# limit. Only a step that does not survive this is measured. --exact measures the share of every
# step (about 5 minutes).
# device: default fr255s, which with fr255 has the smallest budget. steps: a regular expression for
# the steps to measure, e.g. "START|save" (about 5 seconds each).
# The unit-test runner does not enforce the watchdog, a normal app run in the simulator does. The
# script builds a throwaway copy of the app with scripts/watchdog/Probe.mc in it: every step runs
# in a callback of its own. For an exact number a counting loop uses up the rest of the budget, so the
# app stops on purpose after such a measurement and is started again for the next one.
# Exit 0 only when no step is above LIMIT percent (default 75). Waits until no other checkout uses
# the simulator, restarts it, and gives up when it stays away: scripts/sim.sh.
set -u
cd "$(dirname "$0")/.."
ROOT="$PWD"
SDK="${CIQ_SDK:-$HOME/Library/Application Support/Garmin/ConnectIQ/Sdks/connectiq-sdk-mac-9.2.0-2026-06-09-92a1605b2}"
KEY="${CIQ_KEY:-$HOME/.garmin-keys/NextSetDeveloperKey.der}"
LIMIT="${LIMIT:-75}"
SPARE=$((100 - LIMIT))
[ "${1:-}" = "--exact" ] && { SPARE=0; shift; }
DEVICE="${1:-fr255s}"
export PATH="$SDK/bin:$PATH"
source scripts/sim.sh
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"; sim_release' EXIT

python3 scripts/watchdog/probe.py build "$ROOT" "$WORK" "$SPARE" "${2:-}" || exit 1
( cd "$WORK" && monkeyc -f monkey.jungle -d "$DEVICE" -o probe.prg -y "$KEY" ) > "$WORK/build.log" 2>&1
grep -q "BUILD SUCCESSFUL" "$WORK/build.log" || { grep ERROR "$WORK/build.log" | head -20; echo "probe build failed" >&2; exit 1; }

sim_acquire || exit 1
sim_start || exit 1
lost=0
for ((run = 0; run < 60; run++)); do
    sim_run "$WORK/run" 15 "ALL DONE\|Encountered an app crash" "$WORK/probe.prg" "$DEVICE"
    case $? in
        0) lost=0 ;;
        *)  # The app goes on with the next step; the report names the one that was lost.
            lost=$((lost + 1))
            [ "$lost" -ge 3 ] && { echo "the simulator does not answer, stopped after run $run" >&2; break; }
            sim_start || break ;;
    esac
    { echo "--- run $run"; cat "$WORK/run"; } >> "$WORK/log"
    grep -q "ALL DONE" "$WORK/run" && break
done
sim_stop
sim_release
echo "$DEVICE, limit $LIMIT %"
python3 scripts/watchdog/probe.py report "$WORK/log" "$LIMIT"
