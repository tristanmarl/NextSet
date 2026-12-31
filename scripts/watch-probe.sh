#!/bin/bash
# Builds the probe for a real Forerunner 965: bin/NextSetProbe.prg. Installs nothing.
#   scripts/watch-probe.sh
# It is its own app ("NextSet Probe", own app id and storage, no network, no key). Started once on
# the watch, it runs the heavy steps of scripts/watchdog.sh with the same worst-case data three times
# and shows median time and free memory per step (START: again, UP/DOWN: pages, BACK: leave). A step
# that stops the app is shown as CRASHED after the next launch, which goes on with the rest.
# A release build (-r), as in the store. It does not measure the transfer over the phone, the
# battery or the memory peak inside a step: free memory is what is left after a step.
set -u
cd "$(dirname "$0")/.."
ROOT="$PWD"
SDK="${CIQ_SDK:-$HOME/Library/Application Support/Garmin/ConnectIQ/Sdks/connectiq-sdk-mac-9.2.0-2026-06-09-92a1605b2}"
KEY="${CIQ_KEY:-$HOME/.garmin-keys/NextSetDeveloperKey.der}"
export PATH="$SDK/bin:$PATH"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

python3 scripts/watchdog/probe.py watch "$ROOT" "$WORK" || exit 1
( cd "$WORK" && monkeyc -r -f monkey.jungle -d fr965 -o probe.prg -y "$KEY" ) > "$WORK/build.log" 2>&1
grep -q "BUILD SUCCESSFUL" "$WORK/build.log" || { grep ERROR "$WORK/build.log" | head -20; echo "probe build failed" >&2; exit 1; }
mkdir -p bin
cp "$WORK/probe.prg" bin/NextSetProbe.prg
echo "$ROOT/bin/NextSetProbe.prg"
