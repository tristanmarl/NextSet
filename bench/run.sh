#!/bin/bash
# Runs bench scenarios in the simulator (bench/README.md).
#   bench/run.sh [--device fr965] [--all] [--record] [--broken name] [--jobs 2] [names...]
# A name may carry its own watch: random-3@fr255s. For random.sh: --app DIR keeps the build for
# the next call, --without 3,4 leaves steps out of a random run, BENCH_BUDGET is how many seconds
# of the simulator to use before the remaining names are left for later. --jobs splits the names
# over runs that each take a simulator of their own.
# No names: all scenarios but the long ones, with --all those too. --keep keeps the output of every
# run, not only of the failed ones. --record stores the requests of
# every scenario that passes all other checks in bench/recordings/ (check 7). --broken builds the
# app with one bug from bench/app/broken/ and succeeds when the check named there fails on the
# scenario named there; "--broken all" does that for every bug. Needs bench/setup.sh once. Exit 1 when a scenario
# failed; its output is kept and the folder printed. Waits for the simulator like the other
# scripts (scripts/sim.sh). A scenario marked `known` is expected to fail and is not counted;
# when it passes, that is a failure.
# Server port and build are per place in the queue: port 8787 + SIM_SLOT.
set -u
cd "$(dirname "$0")/.."
ROOT="$PWD"
SDK="${CIQ_SDK:-$HOME/Library/Application Support/Garmin/ConnectIQ/Sdks/connectiq-sdk-mac-9.2.0-2026-06-09-92a1605b2}"
KEY="${CIQ_KEY:-$HOME/.garmin-keys/NextSetDeveloperKey.der}"
# The simulator refuses http without this; sim.sh sets it in the place's own simulator.ini.
export SIM_SETTINGS="UseHttpsRequirements=0"
export PATH="$SDK/bin:$PATH"
source scripts/sim.sh

device=fr965
broken=""
all=""
record=""
keep=""
jobs=1
app=""
without=""
names=()
while [ $# -gt 0 ]; do
    case "$1" in
        --device) device="${2:?}"; shift 2 ;;
        --broken) broken="${2:?}"; shift 2 ;;
        --all) all=1; shift ;;
        --record) record=1; shift ;;
        --keep) keep=1; shift ;;
        --jobs) jobs="${2:?}"; shift 2 ;;
        --app) app="${2:?}"; shift 2 ;;
        --without) without="${2:?}"; shift 2 ;;
        -*) sed -n '2,19p' "$0" | cut -c3-; exit 2 ;;
        *) names+=("$1"); shift ;;
    esac
done

if [ "$broken" = all ]; then
    # One place in the queue for all of them: the runs inside keep it.
    trap sim_release EXIT
    sim_acquire || exit 1
    bad=0
    for spec in bench/app/broken/*.json; do
        spec="${spec##*/}"
        bench/run.sh --device "$device" ${keep:+--keep} --broken "${spec%.json}" || bad=1
    done
    exit "$bad"
fi
expect_fail=""
if [ -n "$broken" ]; then
    spec="bench/app/broken/$broken.json"
    [ -f "$spec" ] || { echo "no broken build named $broken" >&2; exit 2; }
    [ ${#names[@]} -eq 0 ] && names=("$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["scenario"])' "$spec")")
    expect_fail="$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["check"])' "$spec")"
fi

WORK="$(mktemp -d)"
server=""
simulator=""
kept="${BENCH_KEPT:-}"
saved=""
LOCK="${TMPDIR:-/tmp}/nextset-bench-monkeyc"

cleanup() {
    trap - EXIT
    trap '' INT TERM
    [ -n "$simulator" ] && sim_stop
    [ -n "$server" ] && kill "$server" 2>/dev/null
    [ "$(readlink "$LOCK" 2>/dev/null)" = "$$" ] && rm -f "$LOCK"
    rm -rf "$WORK"
    sim_release
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# field <name>: one value of the JSON object on stdin, empty for null.
field() { python3 -I -c 'import json,sys; v=json.load(sys.stdin).get(sys.argv[1]); print("" if v is None else v)' "$1"; }

# new_world <name>: a fresh server world; prints the device the scenario wants, or nothing.
new_world() {
    local reply
    reply="$(curl -sS --max-time 120 -H "Content-Type: application/json" -d "{\"name\":\"$1\",\"without\":[$without]}" "$BASE/scenario")" || return 1
    [ -n "$(echo "$reply" | field run)" ] || { echo "$1: $reply" >&2; return 1; }
    echo "$reply" | field device
}

# compile <device>: the bench app for this place's port, built once. Never two monkeyc at a time.
compile() {
    local out="$app/port$BENCH_PORT" holder result=0
    [ -f "$out/bench-$1.prg" ] && return 0
    mkdir -p "$out" || return 1
    until ln -s $$ "$LOCK" 2>/dev/null; do
        holder="$(readlink "$LOCK")"
        [ -n "$holder" ] && ! kill -0 "$holder" 2>/dev/null && rm -f "$LOCK"
        sleep 1
    done
    if [ ! -f "$out/app/monkey.jungle" ]; then
        python3 bench/app/build.py build "$ROOT" "$out/app" ${broken:+--broken "$broken"} || result=1
    fi
    if [ "$result" = 0 ]; then
        ( cd "$out/app" && monkeyc -f monkey.jungle -d "$1" -o "$out/bench-$1.prg" -y "$KEY" ) > "$WORK/build.log" 2>&1
        grep -q "BUILD SUCCESSFUL" "$WORK/build.log" || { grep ERROR "$WORK/build.log" | head -20; echo "bench build for $1 failed" >&2; result=1; }
    fi
    rm -f "$LOCK"
    return "$result"
}

# What the runner needs of every scenario, without a server.
bun -e 'const { scenarios } = await import("./bench/scenarios/index.ts");
console.log(JSON.stringify(Object.fromEntries(scenarios.map(s => [s.name, { long: !!s.long, device: s.device, known: s.known }]))))' > "$WORK/scenarios" || exit 1
if [ ${#names[@]} -eq 0 ]; then
    names=($(python3 -I -c 'import json,sys
print(*[n for n, s in json.load(sys.stdin).items() if sys.argv[1] or not s["long"]])' "$all" < "$WORK/scenarios"))
fi
devices=()
for ((n = 0; n < ${#names[@]}; n++)); do
    name="${names[$n]%@*}"
    on=""
    case "${names[$n]}" in *@*) on="${names[$n]#*@}" ;; esac
    wanted="$(python3 -I -c 'import json,re,sys
s = json.load(sys.stdin)
name = sys.argv[1]
if name not in s and not re.match(r"random-\d+(-live|-sync)?$", name):
    sys.exit("unknown scenario: " + name)
print(s.get(name, {}).get("device") or "")' "$name" < "$WORK/scenarios")" || exit 2
    devices+=("${on:-${wanted:-$device}}")
done
started_all=$SECONDS

# totals <file>: one line over the result lines in it.
totals() {
    awk -v seconds="$((SECONDS - started_all))" '
        $2 == "ok" {ok++} $2 == "known" {known++} $2 == "FAILED" || $0 ~ / did not run$/ {failed++}
        END {printf "%d ok, %d known, %d failed, %d s\n", ok, known, failed, seconds}' "$1"
}

# Several runs, each in a place of its own, taking the next name nobody has taken. Inside another
# run's place a second one would wait for its own parent: then one after the other, as below.
if [ "$jobs" -gt 1 ] && [ -z "${SIM_OWNER:-}" ] && [ ${#names[@]} -gt 1 ]; then
    mkdir "$WORK/claims"
    [ -n "$kept" ] || kept="$(mktemp -d "${TMPDIR:-/tmp}/nextset-bench.XXXXXX")"
    pids=()
    for ((j = 0; j < jobs; j++)); do
        BENCH_CLAIM="$WORK/claims" BENCH_KEPT="$kept" bench/run.sh --device "$device" ${record:+--record} ${keep:+--keep} \
            ${app:+--app "$app"} ${without:+--without "$without"} ${broken:+--broken "$broken"} "${names[@]}" \
            > >(tee "$WORK/job$j") 2>&1 &
        pids+=($!)
    done
    trap 'kill "${pids[@]}" 2>/dev/null; wait; exit 130' INT TERM
    while :; do
        alive=0
        for pid in "${pids[@]}"; do
            kill -0 "$pid" 2>/dev/null || continue
            alive=1
            # All names taken: a run still waiting for a place has nothing left to do.
            if [ "$(ls -d "$WORK"/claims/n* 2>/dev/null | wc -l)" -ge ${#names[@]} ] && [ ! -e "$WORK/claims/place.$pid" ]; then
                kill "$pid" 2>/dev/null
            fi
        done
        [ "$alive" = 0 ] && break
        sleep 1
    done
    bad=0
    for pid in "${pids[@]}"; do
        wait "$pid"
        case $? in 0|143) ;; *) bad=1 ;; esac
    done
    sleep 0.5
    cat "$WORK"/job* > "$WORK/all"
    for name in "${names[@]}"; do
        grep -q "^${name%@*} " "$WORK/all" && continue
        [ -n "${BENCH_BUDGET:-}" ] && continue
        echo "${name%@*} did not run" | tee -a "$WORK/all"
        bad=1
    done
    totals "$WORK/all"
    if [ -n "$(ls -A "$kept")" ]; then echo "output of the runs: $kept"; else rmdir "$kept"; fi
    exit "$bad"
fi

[ -n "$app" ] || app="$WORK"
mkdir -p "$app" || exit 1
app="$(cd "$app" && pwd)"

sim_acquire || exit 1
[ -n "${BENCH_CLAIM:-}" ] && touch "$BENCH_CLAIM/place.$$"
export BENCH_PORT=$((8787 + SIM_SLOT))
BASE="http://127.0.0.1:$BENCH_PORT/_bench"
if curl -s --max-time 2 "$BASE/scenarios" > /dev/null; then
    echo "port $BENCH_PORT is in use" >&2
    exit 1
fi
bundle="$(bun bench/server/build.ts bench/server/app.ts)" || exit 1
bun "$bundle" > "$WORK/server.log" 2>&1 &
server=$!
for ((i = 0; i < 100; i++)); do
    curl -s --max-time 2 "$BASE/scenarios" > /dev/null && break
    kill -0 "$server" 2>/dev/null || break
    sleep 0.2
done
curl -s --max-time 2 "$BASE/scenarios" > /dev/null || { cat "$WORK/server.log"; echo "the bench server did not start" >&2; exit 1; }
simulator=1
sim_start || exit 1

# play <name> <device>: the app's output in $WORK/out, started again as long as it asks for it.
# 2: the simulator went away or hangs.
play() {
    local result stall=0 step=-1 last
    new_world "$1" > /dev/null || return 1
    : > "$WORK/out"
    # Launches in a row that reach no new step and store nothing end the run.
    while [ "$stall" -lt 10 ]; do
        sim_run "$WORK/launch" 40 "^@done\|^@fail\|^benchclosed\|Encountered an app crash" "$app/port$BENCH_PORT/bench-$2.prg" "$2"
        result=$?
        # The robot prints every 10 s: silence without an error is a simulator that hangs.
        [ "$result" = 1 ] && ! grep -q "^Error:" "$WORK/launch" && result=2
        [ "$result" = 2 ] && return 2
        # monkeydo puts a backslash before every double quote of what the app prints.
        # An app that was asked to die leaves an error behind: the judge must not see that one.
        sed '/^@/ s/\\"/"/g' "$WORK/launch" |
            awk '/^@again/ {asked = 1} asked && /^(Error:|Encountered)/ {exit} {print}' > "$WORK/part"
        cat "$WORK/part" >> "$WORK/out"
        last="$(sed -n 's/^@step .*"i":\([0-9]*\).*/\1/p' "$WORK/part" | tail -1)"
        if [ "${last:--1}" -gt "$step" ] || grep -q "^@commit" "$WORK/part"; then
            stall=0
            [ "${last:--1}" -gt "$step" ] && step="$last"
        else
            stall=$((stall + 1))
        fi
        grep -q "^@done\|^@fail" "$WORK/launch" && break
        grep -q "^@again" "$WORK/launch" || break
        # After System.exit() ("quit") the simulator starts no program until it is restarted.
        if grep -q "^benchclosed" "$WORK/launch"; then
            # The simulator writes the app's storage after onStop: closed at once, it is lost.
            sleep 2
            sim_start || return 2
        fi
    done
    return 0
}

# store <name>: the requests of the run just judged, as its recording.
store() {
    mkdir -p bench/recordings
    curl -sS --fail --max-time 120 -H "Content-Type: text/plain" --data-binary "@$WORK/out" "$BASE/recording" |
        python3 -I -c 'import json,sys
json.dump(json.load(sys.stdin), sys.stdout, indent=1, sort_keys=True, ensure_ascii=False)
print()' > "$WORK/recording" || { echo "$1: no recording from the server" >&2; return 1; }
    mv "$WORK/recording" "bench/recordings/$1.json"
}

save_output() {
    [ -n "$kept" ] || kept="$(mktemp -d "${TMPDIR:-/tmp}/nextset-bench.XXXXXX")"
    saved=1
    cp "$WORK/out" "$kept/$1.log"
    curl -sS --max-time 30 "$BASE/log" > "$kept/$1.requests.json"
    cp "$WORK/server.log" "$kept/server-$BENCH_PORT.log"
}

bad=0
held=$SECONDS
longest=0
for ((n = 0; n < ${#names[@]}; n++)); do
    name="${names[$n]%@*}"
    # Not another one when it would probably go past the budget.
    [ -n "${BENCH_BUDGET:-}" ] && [ "$n" -gt 0 ] && [ $((SECONDS - held + longest)) -ge "$BENCH_BUDGET" ] && break
    [ -n "${BENCH_CLAIM:-}" ] && { mkdir "$BENCH_CLAIM/n$n" 2>/dev/null || continue; }
    compile "${devices[$n]}" || exit 1
    started=$SECONDS
    for attempt in 1 2 3; do
        play "$name" "${devices[$n]}"
        result=$?
        [ "$result" != 2 ] && break
        echo "$name: no simulator answer, attempt $attempt" >&2
        sim_start || exit 1
    done
    verdict=""
    [ "$result" = 0 ] && verdict="$(curl -sS --max-time 120 -H "Content-Type: text/plain" --data-binary "@$WORK/out" "$BASE/judge")"
    echo "$verdict" | python3 -I -c '
import json, sys
name, seconds, record, expect_fail = sys.argv[1:5]
known = json.load(open(sys.argv[5])).get(name, {}).get("known")
try:
    verdict = json.load(sys.stdin)
    checks = verdict["checks"]
except Exception:
    print(name, "FAILED", seconds + " s: no verdict")
    sys.exit(1)
# While recording, check 7 has nothing to hold the run against.
failed = [c for c in checks if not c["ok"] and not (record and c["id"] == "7")]
if expect_fail:
    caught = [c for c in failed if c["id"] == expect_fail]
    print(name, "caught" if caught else "NOT CAUGHT", "by check %s, %s s" % (expect_fail, seconds))
    for check in failed:
        print("  check %s: %s" % (check["id"], check["text"]))
    sys.exit(0 if caught else 1)
if known and failed:
    print(name, "known", seconds + " s: " + known)
elif known:
    print(name, "FAILED", seconds + " s: passes now, remove the mark")
else:
    print(name, "FAILED" if failed else "ok", seconds + " s")
for check in failed:
    print("  check %s: %s" % (check["id"], check["text"]))
if known:
    sys.exit(3 if failed else 1)
sys.exit(1 if failed else 0)' "$name" "$((SECONDS - started))" "$record" "$expect_fail" "$WORK/scenarios" > "$WORK/verdict"
    code=$?
    cat "$WORK/verdict"
    cat "$WORK/verdict" >> "$WORK/results"
    case $code in
        0)  [ -n "$record" ] && { store "$name" || bad=1; }
            [ -n "$keep" ] && save_output "$name" ;;
        3)  [ -n "$keep" ] && save_output "$name" ;;
        *)  bad=1
            save_output "$name" ;;
    esac
    [ $((SECONDS - started)) -gt "$longest" ] && longest=$((SECONDS - started))
done
# The run that started the others sums up for all of them.
if [ -z "${BENCH_CLAIM:-}" ]; then
    [ ${#names[@]} -gt 1 ] && totals "$WORK/results"
    [ -n "$saved" ] && echo "output of the runs: $kept"
fi
exit "$bad"
