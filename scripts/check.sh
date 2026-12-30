#!/bin/bash
# The checks of the table "Development speed" in CLAUDE.md.
#   scripts/check.sh [commit]   before a commit: for the files changed against HEAD (or the commit),
#                               untracked ones too: the unit tests on fr965. Bench scenarios that fit
#                               a change in sync, START, saving, upload or storage are named, not run.
#   scripts/check.sh --merge    before a merge to main
#   scripts/check.sh --all      before a release
# A check that passed is not run again while the files it depends on are the same
# (~/.cache/nextset-check); --all runs everything. One line per check with its seconds, the log only
# of a failed one. Exit 0 only when all passed. At most two monkeyc at once, each with its own folder.
set -u
cd "$(dirname "$0")/.."
SDK="${CIQ_SDK:-$HOME/Library/Application Support/Garmin/ConnectIQ/Sdks/connectiq-sdk-mac-9.2.0-2026-06-09-92a1605b2}"
KEY="${CIQ_KEY:-$HOME/.garmin-keys/NextSetDeveloperKey.der}"
export PATH="$SDK/bin:$PATH"
PASSED_DIR="$HOME/.cache/nextset-check"

all="" merge="" base=HEAD
case "${1:-}" in
    --all) all=1 ;;
    --merge) merge=1 ;;
    -*) sed -n '2,10p' "$0" | cut -c3-; exit 2 ;;
    ?*) base="$1" ;;
esac

# What to run. tests and builds are lists of devices; hints are printed, not run.
tests="" builds="" bench="" watchdog="" contract="" buntest="" syntax="" hints=""
# hint <scenarios>: once each.
hint() {
    local name
    for name in "$@"; do case " $hints " in *" $name "*) ;; *) hints="$hints $name" ;; esac; done
}
if [ -n "$all" ]; then
    tests="fr965 fr255s fenix6xpro" builds="fenix7s fr255s" bench=1 watchdog=--exact contract=1 buntest=1
elif [ -n "$merge" ]; then
    tests="fr965 fenix6xpro" builds="fenix7s fr255s" bench=1 watchdog=quick
else
    changed="$(git diff --name-only "$base" -- && git ls-files --others --exclude-standard)" || exit 2
    benched=""
    while IFS= read -r file; do
        case "$file" in
            "" | *.md | docs/* | resources/icon/* | LICENSE* | .gitignore) ;;
            bench/server/* | bench/scenarios/*) buntest=1 contract=1 benched=1 ;;
            bench/contract*) contract=1 ;;
            bench/*) benched=1 ;;
            scripts/test.sh | scripts/sim.sh) tests=fr965 ;;
            scripts/watchdog*) syntax="$syntax scripts/watchdog.sh" ;;
            scripts/*.sh) syntax="$syntax $file" ;;
            # Screens and pure logic: no bench scenario to name.
            tests/* | source/ui/* | source/DotsLogic.mc | source/EditorLogic.mc | source/FinishLogic.mc | \
                source/QuestionLogic.mc | source/BuzzLogic.mc | source/RestClock.mc | source/TextWrap.mc | \
                source/ErrorCodes.mc) tests=fr965 ;;
            # Every other source file is sync, START, saving, upload or storage, a new one too.
            source/LiftosaurSync.mc | source/Catalog.mc | source/Liftosaur*.mc) tests=fr965; hint full program-changed ;;
            source/UploadLogic.mc) tests=fr965; hint full sameday ;;
            source/Store.mc | source/Model.mc) tests=fr965; hint full die-upload ;;
            source/Session*.mc) tests=fr965; hint full edits ;;
            source/*) tests=fr965; hint full offline ;;
            *) tests=fr965 ;;
        esac
    done <<< "$changed"
fi
if [ -z "$tests$builds$bench$watchdog$contract$buntest$syntax" ]; then
    echo "nothing to check"
    [ -n "${benched:-}" ] && echo "not run: bench changed, run the scenarios you touched: bench/run.sh <name>"
    exit 0
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/nextset-check.XXXXXX")"
mkdir -p "$PASSED_DIR"
pids=""
trap '[ -n "$pids" ] && kill $pids 2>/dev/null; wait' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

APP="source resources resources-launcher40 monkey.jungle manifest.xml"

# The files a check depends on, as one hash.
content() {
    git ls-files -z --cached --others --exclude-standard -- "$@" |
        xargs -0 shasum 2>/dev/null | shasum | cut -c1-40
}

# check <name> "<paths it depends on>" <command...>
check() {
    local name="$1" paths="$2" key started=$SECONDS slug
    shift 2
    slug="$(echo "$name" | tr -c 'A-Za-z0-9\n-' _)"
    key="$({ echo "$name $SDK $*"; content $paths; } | shasum | cut -c1-40)"
    if [ -z "$all" ] && [ "$(cat "$PASSED_DIR/$slug" 2>/dev/null)" = "$key" ]; then
        printf 'same %-28s passed before on this content\n' "$name"
        return
    fi
    if "$@" > "$WORK/$slug.log" 2>&1; then
        printf 'ok   %-28s %4d s\n' "$name" $((SECONDS - started))
        echo "$key" > "$PASSED_DIR/$slug"
        rm "$WORK/$slug.log"
    else
        printf 'FAIL %-28s %4d s  %s\n%s\n' "$name" $((SECONDS - started)) "$WORK/$slug.log" \
            "$(tail -25 "$WORK/$slug.log" | sed 's/^/     /')"
        : > "$WORK/$slug.failed"
    fi
}

# Runs next to what follows, until the next "wait".
beside() { "$@" & pids="$pids $!"; }
# Inside a place of sim.sh two runs would share it: one after the other then.
sim_beside() { if [ -n "${SIM_OWNER:-}" ]; then "$@"; else beside "$@"; fi; }

build() {
    local out="$WORK/build-$1"
    mkdir -p "$out" && monkeyc -f monkey.jungle -d "$1" -o "$out/NextSet.prg" -y "$KEY" > "$out/log" 2>&1
    local result=$?
    cat "$out/log"
    grep -q "BUILD SUCCESSFUL" "$out/log" && rm -rf "$out" && return "$result"
    return 1
}

bench_runs() {
    local device
    if [ -z "$all" ]; then
        check "bench" "$APP bench scripts/sim.sh" bench/run.sh
        return
    fi
    for device in fr965 fr255s fenix6xpro; do
        check "bench $device" "$APP bench scripts/sim.sh" bench/run.sh --device "$device"
    done
    check "bench --all" "$APP bench scripts/sim.sh" bench/run.sh --all
    check "bench --broken all" "$APP bench scripts/sim.sh" bench/run.sh --broken all
}

for file in $syntax; do check "bash -n $file" "$file" bash -n "$file"; done
[ -n "$contract" ] && beside check "bench/contract.sh" "bench/contract bench/contract.sh bench/server bench/setup.sh" bench/contract.sh
[ -n "$buntest" ] && beside check "bun test bench/server" "bench/server bench/scenarios bench/recordings" bun test bench/server
for device in $builds; do beside check "build $device" "$APP" build "$device"; done
wait
tests_check() {
    check "tests $1" "$APP tests tests.jungle scripts/test.sh scripts/sim.sh" env TEST_DEVICE="$1" scripts/test.sh
}
watchdog_check() {
    local exact=""
    [ -z "$watchdog" ] && return
    [ "$watchdog" = --exact ] && exact=--exact
    check "watchdog${exact:+ $exact}" "$APP scripts/watchdog scripts/watchdog.sh scripts/sim.sh" scripts/watchdog.sh $exact
}
# The bench is the long one: it gets a place of its own, the rest share the other one.
tests_then_watchdog() {
    local device
    for device in $tests; do tests_check "$device"; done
    watchdog_check
}
if [ -n "$bench" ]; then
    sim_beside bench_runs
    sim_beside tests_then_watchdog
else
    n=0
    for device in $tests; do
        sim_beside tests_check "$device"
        n=$((n + 1))
        [ $((n % 2)) = 0 ] && wait
    done
    wait
    watchdog_check
fi
wait
pids=""
[ -n "$all" ] && echo "not run: bench/random.sh (a night)"
[ -n "$hints" ] && echo "not run: the change touches sync, START, saving, upload or storage: bench/run.sh$hints"
[ -n "${benched:-}" ] && echo "not run: bench changed, run the scenarios you touched: bench/run.sh <name>"

if ls "$WORK"/*.failed >/dev/null 2>&1; then
    exit 1
fi
rm -rf "$WORK"
