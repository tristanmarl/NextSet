#!/bin/bash
# Builds the unit-test target and runs it in the simulator (FR965, or TEST_DEVICE, e.g. fenix6xpro).
#   scripts/test.sh                                  all tests
#   scripts/test.sh SameDayTests QueueTests.testX    the tests of these modules, these single tests
# Exit 0 only when every chosen test ran once and the summary reads
# "PASSED (passed=N, failed=0, errors=0)".
# Garmin's simulator crashes about 50 seconds after a program is loaded, so the tests run in parts,
# each in a fresh simulator, over two places of the queue when both are free (scripts/sim.sh). A
# part whose simulator goes away runs again. Each part is a build of its own with only its tests
# marked: monkeydo takes test names, but cuts the list off after about 1000 characters.
set -u
cd "$(dirname "$0")/.."
SDK="${CIQ_SDK:-$HOME/Library/Application Support/Garmin/ConnectIQ/Sdks/connectiq-sdk-mac-9.2.0-2026-06-09-92a1605b2}"
KEY="${CIQ_KEY:-$HOME/.garmin-keys/NextSetDeveloperKey.der}"
TIMEOUT="${TEST_TIMEOUT:-120}"
DEVICE="${TEST_DEVICE:-fr965}"
export PATH="$SDK/bin:$PATH"

# Seconds of the slow tests on an idle Mac, only used to share them out. Every other test: 0.02.
PART_SECONDS=20
WEIGHTS='FuzzTests.testFuzzFieldSweepOfStoredRecords 7.9
FuzzTests.testFuzzFieldSweepOfReplies 6.4
FuzzTests.testFuzzSyncReplyHandlers 4.2
FuzzTests.testFuzzStoreLoadPaths 4.1
FuzzTests.testFuzzValidatedSessionConsumers 2.6
FuzzTests.testFuzzParseRoutine 2.5
FuzzTests.testFuzzCreateSessionFromStoredRoutine 1.3
FuzzTests.testFuzzHandlerStateMatrix 1.3
FuzzTests.testFuzzStoredSessionValidators 1.1'

# "file name" for every test. The name is the runner's: the module a (:test) function is in, then the
# function; a test outside any module has the function's name alone.
all_tests() {
    awk 'FNR == 1 {marked = 0; module = ""; file = FILENAME; sub(/.*\//, "", file); sub(/[.]mc$/, "", file)}
        /^module / {module = $2; sub(/[{].*/, "", module); module = module "."}
        /^}/ {module = ""}
        /\(:test\)/ {marked = 1}
        marked && /function / {name = $0; sub(/.*function +/, "", name); sub(/[( ].*/, "", name)
            print file, module name; marked = 0}' tests/*.mc
}

# "name PASS|FAIL|ERROR" for every test that finished in this output.
results() {
    awk '/^Executing test / {name = $3; sub(/[.][.][.]$/, "", name)}
        name != "" && /^(PASS|FAIL|ERROR)[ \r]*$/ {print name, $1; name = ""}' "$1"
}

# run_part <number>: in a fresh simulator, again when that goes away before the summary.
run_part() {
    local part="$1" try
    for try in 1 2 3; do
        sim_start || return 1
        if sim_run "$WORK/log.$part" "$TIMEOUT" "^PASSED (\|^FAILED (" "$WORK/part.$part/$DEVICE.prg" "$DEVICE" -t; then
            results "$WORK/log.$part" > "$WORK/results.$part"
            return 0
        fi
        echo "part $part: the simulator was closed, crashed or silent, try $try" >&2
    done
    tail -5 "$WORK/log.$part" >&2
    return 1
}

# build_part <number>: the unit-test build of a copy of tests/ in which only this part is marked.
build_part() {
    local dir="$WORK/part.$1" file
    mkdir -p "$dir" && cp -R tests "$dir/tests" && cp tests.jungle manifest.xml "$dir/" &&
        ln -s "$PWD/source" "$PWD/resources" "$dir/" || return 1
    for file in "$dir"/tests/*.mc; do
        # The mark is emptied, not removed, so line numbers in a stack trace stay right.
        awk -v chosen="$WORK/names.$1" '
            BEGIN {while ((getline line < chosen) > 0) keep[line] = 1}
            {text[NR] = $0}
            /^module / {module = $2; sub(/[{].*/, "", module); module = module "."}
            /^}/ {module = ""}
            /\(:test\)/ {mark = NR}
            mark && /function / {name = $0; sub(/.*function +/, "", name); sub(/[( ].*/, "", name)
                if (!((module name) in keep)) sub(/\(:test\)/, "", text[mark]); mark = 0}
            END {for (i = 1; i <= NR; i++) print text[i]}' "$file" > "$file.new" && mv "$file.new" "$file"
    done
    if ! monkeyc --unit-test -f "$dir/tests.jungle" -d "$DEVICE" -o "$dir/$DEVICE.prg" -y "$KEY" > "$dir/build.log" 2>&1 ||
        ! grep -q "BUILD SUCCESSFUL" "$dir/build.log"; then
        cat "$dir/build.log"
        return 1
    fi
}

# Takes a place and runs the parts that nobody else has taken.
work() {
    local part
    source scripts/sim.sh
    trap sim_release EXIT
    trap 'exit 143' TERM INT
    sim_acquire || return 1
    : > "$WORK/holds.$$"
    for part in $(cd "$WORK" && ls -d part.* | sed 's/part[.]//'); do
        mkdir "$WORK/claim.$part" 2>/dev/null || continue
        run_part "$part" || return 1
        : > "$WORK/done.$part"
    done
    sim_stop
}

if [ "${1:-}" = --worker ]; then
    WORK="$2"
    work
    exit
fi

# One folder per run: monkeyc writes gen and mir next to its output.
WORK="$(mktemp -d)"
workers=""
trap '[ -n "$workers" ] && kill $workers 2>/dev/null; wait; rm -rf "$WORK"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

all_tests > "$WORK/all"
if [ $# -eq 0 ]; then
    awk '{print $2}' "$WORK/all" > "$WORK/chosen"
else
    for name in "$@"; do
        awk -v n="$name" '$1 == n || $2 == n {found = 1; print $2} END {exit !found}' "$WORK/all" >> "$WORK/chosen" || {
            echo "no test or module named $name. Modules: $(awk '{print $1}' "$WORK/all" | sort -u | tr '\n' ' ')" >&2
            exit 2
        }
    done
    sort -u "$WORK/chosen" -o "$WORK/chosen"
fi
total="$(wc -l < "$WORK/chosen" | tr -d ' ')"

# Longest first, each into the part with the least time so far.
parts="$(echo "$WEIGHTS" | awk -v part="$PART_SECONDS" -v work="$WORK" '
    NR == FNR {w[$1] = $2; next}
    {name[++n] = $1; s[n] = ($1 in w) ? w[$1] : 0.02; sum += s[n]}
    END {
        count = int(sum / part); if (count * part < sum) count++
        for (k = 1; k <= n; k++) {
            best = 0
            for (i = 1; i <= n; i++) if (!(i in used) && (!best || s[i] > s[best])) best = i
            used[best] = 1; low = 1
            for (i = 2; i <= count; i++) if (load[i] < load[low]) low = i
            load[low] += s[best]; print name[best] > (work "/names." low)
        }
        print count
    }' - "$WORK/chosen")"

# Built before queueing, and one at a time: check.sh runs two of this script.
for ((i = 1; i <= parts; i++)); do
    build_part "$i" || { echo "test build failed" >&2; exit 1; }
done

if [ -n "${SIM_OWNER:-}" ] || [ "$parts" = 1 ]; then
    # Inside a place already, or nothing to share out.
    (work)
else
    for ((i = 0; i < parts && i < ${SIM_SLOTS:-2}; i++)); do
        bash scripts/test.sh --worker "$WORK" &
        workers="$workers $!"
    done
    # A worker may still wait for a place when the others have done everything.
    while [ "$(ls "$WORK" | grep -c '^done[.]')" -lt "$parts" ]; do
        alive=""
        for i in $workers; do kill -0 "$i" 2>/dev/null && alive=1; done
        [ -z "$alive" ] && break
        sleep 0.5
    done
    # Only the waiting ones: a worker with a place is about to close its simulator.
    for i in $workers; do [ -f "$WORK/holds.$i" ] || kill "$i" 2>/dev/null; done
    wait
    workers=""
fi

cat "$WORK"/results.* 2>/dev/null > "$WORK/results"
passed="$(grep -c ' PASS$' "$WORK/results")"
failed="$(grep -c ' FAIL$' "$WORK/results")"
errors="$(grep -c ' ERROR$' "$WORK/results")"

# What a test printed, without the fuzz breadcrumbs, of which only the last one matters.
for name in $(awk '$2 != "PASS" {print $1}' "$WORK/results" | head -5); do
    cat "$WORK"/log.* 2>/dev/null | awk -v n="Executing test $name..." 'index($0, n) == 1 {on = 1}
        on && /^fz / {last = $0; next} on {print} on && /^(FAIL|ERROR)/ {if (last) print "last: " last; exit}' | head -30
done

# Every chosen test exactly once.
if ! cmp -s <(sort "$WORK/chosen") <(awk '{print $1}' "$WORK/results" | sort); then
    echo "FAILED: $total tests chosen, $(wc -l < "$WORK/results" | tr -d ' ') results" >&2
    exit 1
fi
if [ "$failed" = 0 ] && [ "$errors" = 0 ]; then
    echo "PASSED (passed=$passed, failed=0, errors=0)"
else
    echo "FAILED (passed=$passed, failed=$failed, errors=$errors)"
    exit 1
fi
