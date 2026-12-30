#!/bin/bash
# Builds the unit-test target and runs it in the simulator (FR965, or TEST_DEVICE, e.g. fenix6xpro).
# Exit 0 only when the summary reads "PASSED (passed=N, failed=0, errors=0)".
# monkeydo may exit 1 after a passing run, so the summary line, not its exit code, decides.
# With a name (scripts/test.sh RestRingTests.testRestRingFraction) only that test runs.
# Waits until no other checkout uses the simulator, restarts it (a stale one hangs monkeydo) and
# tries again when it is closed or does not answer: scripts/sim.sh. Garmin's simulator sometimes
# crashes by itself about 50 seconds after its start, which is within a full run.
set -u
cd "$(dirname "$0")/.."
SDK="${CIQ_SDK:-$HOME/Library/Application Support/Garmin/ConnectIQ/Sdks/connectiq-sdk-mac-9.2.0-2026-06-09-92a1605b2}"
KEY="${CIQ_KEY:-$HOME/.garmin-keys/NextSetDeveloperKey.der}"
TIMEOUT="${TEST_TIMEOUT:-120}"
DEVICE="${TEST_DEVICE:-fr965}"
export PATH="$SDK/bin:$PATH"
source scripts/sim.sh
mkdir -p bin
# One file per watch, so a build for another watch does not replace the one that is waiting.
PRG="bin/NextSet-tests-$DEVICE.prg"
LOG="$(mktemp)"
trap 'rm -f "$LOG"; sim_release' EXIT

if ! monkeyc --unit-test -f tests.jungle -d "$DEVICE" -o "$PRG" -y "$KEY" 2>&1 | tee "$LOG" | grep -q "BUILD SUCCESSFUL"; then
    cat "$LOG"
    echo "test build failed" >&2
    exit 1
fi

sim_acquire || exit 1
for attempt in 1 2 3; do
    sim_start || exit 1
    sim_run "$LOG" "$TIMEOUT" "^PASSED (\|^FAILED (" "$PRG" "$DEVICE" -t "$@"
    case $? in
        0) break ;;
        1) echo "no answer within ${TIMEOUT} s, try $attempt" >&2; [ "$attempt" = 2 ] && break ;;
        2) echo "the simulator was closed or crashed, try $attempt" >&2 ;;
    esac
done
sim_release

SUMMARY="$(grep -E "^(PASSED|FAILED) \(" "$LOG" | tail -1)"
if [ -z "$SUMMARY" ]; then
    grep -E "FAIL|ERROR|Exception" "$LOG" | head -20
    echo "no test summary within ${TIMEOUT}s" >&2
    exit 1
fi
grep -E "FAIL|ERROR \(|Exception" "$LOG" | head -20
echo "$SUMMARY"
[[ "$SUMMARY" =~ ^PASSED\ \(passed=([0-9]+),\ failed=0,\ errors=0\)$ ]]
