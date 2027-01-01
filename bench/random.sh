#!/bin/bash
# Random workouts on all three watches (bench/README.md, "Random runs").
#   bench/random.sh [--hours 8 | --minutes 30 | --seeds 10] [--from 1] [--jobs 2] [--long]
# Runs seed after seed, without --from the one after the last seed it has run. A failed seed is run
# once more, and when it fails again, steps are left out as long as the same check still fails. All
# of it goes to ${NEXTSET_BENCH:-~/.cache/nextset-bench}/random/<date>/: a line per seed in
# summary.txt, the output of each failure and the shortest steps. Gives the simulator free every
# five minutes at most. --jobs simulators run seeds side by side; --long runs the long scenarios
# before the first seed, so that one command does a whole night. Exit 1 when a seed failed or could not run.
set -u
cd "$(dirname "$0")/.."

watches=(fr965 fr255s fenix6xpro)
seeds=0
seconds=$((8 * 3600))
from=""
jobs=2
long=""
while [ $# -gt 0 ]; do
    case "$1" in
        --hours) seconds=$((${2:?} * 3600)); shift 2 ;;
        --minutes) seconds=$((${2:?} * 60)); shift 2 ;;
        --seeds) seeds="${2:?}"; seconds=0; shift 2 ;;
        --from) from="${2:?}"; shift 2 ;;
        --jobs) jobs="${2:?}"; shift 2 ;;
        --long) long=1; shift ;;
        *) sed -n '2,10p' "$0" | cut -c3-; exit 2 ;;
    esac
done

base="${NEXTSET_BENCH:-$HOME/.cache/nextset-bench}/random"
dir="$base/$(date +%F)"
mkdir -p "$dir" || exit 1
if [ -z "$from" ]; then
    last="$(cat "$base"/*/summary.txt 2>/dev/null | sed -n 's/^seed \([0-9]*\) .*/\1/p' | sort -n | tail -1)"
    from=$((${last:-0} + 1))
fi
# One build for the whole run: every seed sees the same app, also when the source changes meanwhile.
rm -rf "$dir/build"

total=0
passed=0
failed=()
unstable=()
broken=()
long_failed=()
# An idle Mac would go to sleep in the middle of the night.
command -v caffeinate > /dev/null && caffeinate -i -w $$ &

say() { echo "$1" | tee -a "$dir/summary.txt"; }
watch() { echo "${watches[$(($1 % ${#watches[@]}))]}"; }
# Every fourth seed with the live workout on, every second of those with the watch taking over phone
# changes (8 and the three watches have no common divisor).
name() {
    if (($1 % 8 == 0)); then echo "random-$1-sync"; elif (($1 % 4 == 0)); then echo "random-$1-live"; else echo "random-$1"; fi
}
# The ids of the checks that failed, from what run.sh printed for one seed.
checks() { sed -n 's/^  check \([^:]*\):.*/\1/p' | sort -u | tr '\n' ' '; }

# again <seed> <left-out steps>: one run; its result in $result.
again() {
    result="$(bench/run.sh --app "$dir/build" ${2:+--without "$2"} "$(name "$1")@$(watch "$1")" 2>&1)"
}

# Copies what run.sh kept of a failed seed, under the name given.
keep() {
    local from_dir
    from_dir="$(echo "$1" | sed -n 's/^output of the runs: //p')"
    [ -n "$from_dir" ] || return 0
    [ -f "$from_dir/$2.log" ] && cp "$from_dir/$2.log" "$dir/$3.log"
    [ -f "$from_dir/$2.requests.json" ] && cp "$from_dir/$2.requests.json" "$dir/$3.requests.json"
    cat "$from_dir"/server-*.log > "$dir/$3.server.log" 2>/dev/null
    rm -rf "$from_dir"
}

# shrink <seed> <check>: sets $without to the steps that can be left out with the check still failing.
shrink() {
    local left size at tries=0 part candidate
    without=""
    left=($(bun -e 'const { randomScenario } = await import("./bench/server/random.ts");
        const [seed, name] = process.argv.slice(1);
        console.log(randomScenario(Number(seed), name.endsWith("-sync")).optional.join(" "))' "$1" "$(name "$1")"))
    optional=${#left[@]}
    size=$(((${#left[@]} + 1) / 2))
    while [ "$size" -ge 1 ]; do
        at=0
        while [ "$at" -lt "${#left[@]}" ] && [ "$tries" -lt 40 ]; do
            part="$(echo "${left[@]:$at:$size}" | tr ' ' ',')"
            candidate="${without:+$without,}$part"
            again "$1" "$candidate"
            tries=$((tries + 1))
            # A run with nothing left to judge fails too, but it does not show the bug.
            if echo "$result" | grep -v "nothing to check" | checks | grep -qw -- "$2"; then
                keep "$result" "$(name "$1")" "seed-$1.shortest"
                without="$candidate"
                left=(${left[@]+"${left[@]:0:$at}"} ${left[@]+"${left[@]:$((at + size))}"})
            else
                keep "$result" "$(name "$1")" "seed-$1.try"
                at=$((at + size))
            fi
        done
        [ "${#left[@]}" = 0 ] && break
        size=$((size / 2))
    done
    rm -f "$dir/seed-$1".try.*
    needed=${#left[@]}
    bun -e 'const { randomScenario } = await import("./bench/server/random.ts");
        const [seed, without, name] = process.argv.slice(1);
        const { steps, world } = randomScenario(Number(seed), name.endsWith("-sync"));
        const left = new Set(without.split(",").filter(Boolean).map(Number));
        console.log("unit " + world.unit + "\n\n" + world.text + "\n");
        console.log("--without " + without + "\n");
        steps.forEach((step, i) => left.has(i) || console.log(i + " " + JSON.stringify(step)));' \
        "$1" "$without" "$(name "$1")" > "$dir/seed-$1.steps.txt"
}

# failure <seed> <first result>
failure() {
    local first ids second text check
    first="$2"
    ids="$(echo "$first" | checks)"
    check="${ids%% *}"
    text="$(echo "$first" | grep -m1 "^  check ${check:-none}:" | cut -c3-)"
    [ -n "$check" ] || text="$(echo "$first" | grep -m1 "^$(name "$1") ")"
    again "$1" ""
    second="$result"
    keep "$second" "$(name "$1")" "seed-$1.second"
    if [ -n "$check" ] && echo "$second" | checks | grep -qw -- "$check"; then
        shrink "$1" "$check"
        failed+=("$1")
        say "seed $1 $(watch "$1") FAILED, again too; $needed of $optional optional steps needed; $text"
    else
        unstable+=("$1")
        say "seed $1 $(watch "$1") FAILED once, not stable (second run: $(echo "$second" | grep -m1 "^$(name "$1") ")); $text"
    fi
}

summary() {
    say "$total seeds: $passed ok, ${#failed[@]} failed (${failed[*]-}), ${#unstable[@]} not stable (${unstable[*]-}), ${#broken[@]} did not run (${broken[*]-}), ${#long_failed[@]} long scenarios failed (${long_failed[*]-})"
    echo "$dir"
}
trap 'summary; exit 130' INT TERM

say "# $(date '+%F %T') from seed $from, $(git rev-parse --short HEAD)"
if [ -n "$long" ]; then
    todo=($(bun -e 'const { scenarios } = await import("./bench/scenarios/index.ts");
        console.log(scenarios.filter((s) => s.long).map((s) => s.name).join(" "))'))
    mkdir -p "$dir/long"
    round=0
    # In rounds, like the seeds, so that others get the simulator in between. Names that the budget
    # of one round left over are run in the next.
    while [ "${#todo[@]}" -gt 0 ]; do
        round=$((round + 1))
        result="$(BENCH_KEPT= BENCH_BUDGET=300 bench/run.sh --jobs "$jobs" --app "$dir/build" "${todo[@]}" 2>&1)"
        kept="$(echo "$result" | sed -n 's/^output of the runs: //p')"
        if [ -n "$kept" ]; then
            for file in "$kept"/*; do cp "$file" "$dir/long/$round-${file##*/}"; done
            rm -rf "$kept"
        fi
        left=()
        for name in "${todo[@]}"; do
            line="$(echo "$result" | grep -m1 -E "^$name (ok|known|FAILED|did not run)")"
            if [ -z "$line" ]; then
                left+=("$name")
                continue
            fi
            say "$line"
            echo "$result" | awk -v name="$name" '$1 == name {on = 1; next} on && /^  check / {print; next} {on = 0}' |
                tee -a "$dir/summary.txt"
            case "$line" in
                *" FAILED "*) long_failed+=("$name") ;;
                *" did not run") broken+=("$name") ;;
            esac
        done
        if [ "${#left[@]}" = "${#todo[@]}" ]; then
            echo "$result" | tee -a "$dir/errors.txt" | tail -3
            broken+=("${left[@]}")
            say "did not run: ${left[*]}"
            break
        fi
        todo=(${left[@]+"${left[@]}"})
    done
fi
next="$from"
tries=0
started=$SECONDS
while :; do
    budget=300
    if [ "$seeds" -gt 0 ]; then
        remaining=$((seeds - total))
        [ "$remaining" -le 0 ] && break
    else
        remaining=10
        rest=$((seconds - (SECONDS - started)))
        [ "$rest" -le 0 ] && break
        [ "$rest" -lt "$budget" ] && budget="$rest"
    fi
    [ "$remaining" -gt 10 ] && remaining=10
    batch=()
    for ((i = 0; i < remaining; i++)); do
        batch+=("$(name $((next + i)))@$(watch $((next + i)))")
    done
    output="$(BENCH_BUDGET=$budget bench/run.sh --jobs "$jobs" --app "$dir/build" "${batch[@]}" 2>&1)"

    # What run.sh printed for each seed it got to: its line, then its failed checks.
    done_now=0
    while :; do
        block="$(echo "$output" | awk -v name="$(name "$next")" '
            $1 == name && ($2 == "ok" || $2 == "FAILED") {on = 1; print; next}
            on && /^  check / {print; next}
            {on = 0}')"
        [ -n "$block" ] || break
        total=$((total + 1))
        done_now=$((done_now + 1))
        if [ "$(echo "$block" | awk 'NR == 1 {print $2}')" = ok ]; then
            passed=$((passed + 1))
            say "seed $next $(watch "$next") ok $(echo "$block" | awk 'NR == 1 {print $3}') s"
        else
            # run.sh keeps all failures of a batch in one folder.
            kept="$(echo "$output" | sed -n 's/^output of the runs: //p')"
            cp "$kept/$(name "$next").log" "$dir/seed-$next.log" 2>/dev/null
            cp "$kept/$(name "$next").requests.json" "$dir/seed-$next.requests.json" 2>/dev/null
            cat "$kept"/server-*.log > "$dir/seed-$next.server.log" 2>/dev/null
            failure "$next" "$block"
        fi
        next=$((next + 1))
        [ "$seeds" -gt 0 ] && [ "$total" -ge "$seeds" ] && break
    done
    kept="$(echo "$output" | sed -n 's/^output of the runs: //p')"
    [ -n "$kept" ] && rm -rf "$kept"

    if [ "$done_now" = 0 ]; then
        # Nothing ran at all: port in use, no simulator, a build that fails. Wait and try again.
        tries=$((tries + 1))
        echo "$output" | tee -a "$dir/errors.txt" | tail -3
        if [ "$tries" -ge 3 ]; then
            total=$((total + 1))
            broken+=("$next")
            say "seed $next $(watch "$next") did not run: $(echo "$output" | tail -1)"
            next=$((next + 1))
            tries=0
        fi
        sleep 30
    else
        tries=0
    fi
done
summary
[ "${#failed[@]}" = 0 ] && [ "${#unstable[@]}" = 0 ] && [ "${#broken[@]}" = 0 ] && [ "${#long_failed[@]}" = 0 ]
