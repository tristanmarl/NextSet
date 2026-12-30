#!/bin/bash
# One simulator for everybody. A Mac runs one Connect IQ simulator, and test.sh and watchdog.sh have
# to restart it, so two runs at once would close it on each other. Every user takes a place in a
# queue that all checkouts and worktrees of this Mac share; first come, first served.
#
#   scripts/sim.sh <command> [args]    wait for the simulator, run the command, let the next one go
#   source scripts/sim.sh              the functions below, for scripts (needs SDK, the SDK folder)
#
# A place whose process has ended (also with kill -9) is skipped. Waiting ends after SIM_WAIT seconds
# (default 2400). A command inside sim.sh may call test.sh: it keeps the place it already has.

SIM_QUEUE="${SIM_QUEUE:-/tmp/nextset-simulator-$(id -u)}"
SIM_WAIT="${SIM_WAIT:-2400}"
SIM_TICKET=""

# Process id and start time: a process id alone can be reused by another program.
_sim_id() { echo "$1 $(LC_ALL=C ps -o lstart= -p "$1" 2>/dev/null)"; }
_sim_alive() { [ -n "$1" ] && [ "$(_sim_id "${1%% *}")" = "$1" ] && [ "$1" != "${1%% *} " ]; }
_sim_name() { ps -o command= -p "${1%% *}" 2>/dev/null | cut -c1-80; }

# Waits for our turn. 0: the simulator is ours until sim_release.
sim_acquire() {
    local me holder first file told="" since=$SECONDS
    holder="$(readlink "$SIM_QUEUE/lock" 2>/dev/null)"
    [ -n "${SIM_OWNER:-}" ] && [ "$holder" = "$SIM_OWNER" ] && _sim_alive "$holder" && return 0
    mkdir -p "$SIM_QUEUE" || return 1
    me="$(_sim_id $$)"
    SIM_TICKET="$SIM_QUEUE/$(date +%s)-$(printf %06d $$).ticket"
    echo "$me" > "$SIM_TICKET.new" && mv "$SIM_TICKET.new" "$SIM_TICKET" || return 1
    while :; do
        first=""
        for file in "$SIM_QUEUE"/*.ticket; do
            _sim_alive "$(cat "$file" 2>/dev/null)" && { first="$file"; break; }
            rm -f "$file"
        done
        holder="$(readlink "$SIM_QUEUE/lock" 2>/dev/null)"
        if [ "$first" = "$SIM_TICKET" ]; then
            # Only the first in line clears a lock its owner left behind, so nobody clears a new one.
            [ -n "$holder" ] && ! _sim_alive "$holder" && rm -f "$SIM_QUEUE/lock"
            if ln -s "$me" "$SIM_QUEUE/lock" 2>/dev/null; then
                rm -f "$SIM_TICKET"
                SIM_TICKET=""
                export SIM_OWNER="$me"
                [ -n "$told" ] && echo "simulator free after $((SECONDS - since)) s" >&2
                return 0
            fi
        fi
        if [ "$told" != "$holder" ] && [ -n "$holder" ]; then
            echo "waiting for the simulator, in use by: $(_sim_name "$holder") (${holder%% *})" >&2
            told="$holder"
        fi
        if [ $((SECONDS - since)) -ge "$SIM_WAIT" ]; then
            echo "no simulator within $SIM_WAIT s, still in use by: $(_sim_name "$holder")" >&2
            rm -f "$SIM_TICKET"
            return 1
        fi
        sleep 1
    done
}

# Lets the next one go. Does nothing when the place belongs to a script around this one.
sim_release() {
    [ -n "$SIM_TICKET" ] && rm -f "$SIM_TICKET" "$SIM_TICKET.new"
    [ "$(readlink "$SIM_QUEUE/lock" 2>/dev/null)" = "$(_sim_id $$)" ] && rm -f "$SIM_QUEUE/lock"
    return 0
}

# Found by the program file: "pgrep -f" also finds shells that only mention the simulator.
sim_pid() { ps -axo pid=,comm= | awk '/ConnectIQ\.app\/Contents\/MacOS\/simulator$/ {print $1}'; }

sim_stop() {
    local i pid
    pkill -f "^[^ ]*java .*MonkeyDoDeux" 2>/dev/null
    for ((i = 0; i < 40; i++)); do
        pid="$(sim_pid)"
        [ -z "$pid" ] && return 0
        # Asked twice nicely, then not any more.
        case "$i" in 0|10) kill $pid 2>/dev/null ;; 20) kill -9 $pid 2>/dev/null ;; esac
        sleep 0.25
    done
    return 1
}

# A fresh simulator that accepts programs. Opening it while the old one is still closing gets lost,
# so this waits for the old one to end and for the new one to listen (ports 1234 and up).
sim_start() {
    local try i pid
    for try in 1 2 3; do
        sim_stop
        sleep 0.5
        open -g "$SDK/bin/ConnectIQ.app"
        for ((i = 0; i < 60; i++)); do
            pid="$(sim_pid | head -1)"
            if [ -n "$pid" ] && lsof -nP -a -p "$pid" -iTCP -sTCP:LISTEN 2>/dev/null | grep -q ":123[0-9] "; then
                sleep 1
                return 0
            fi
            [ -z "$pid" ] && [ "$i" -ge 20 ] && break
            sleep 0.25
        done
        echo "simulator did not start, try $try" >&2
    done
    return 1
}

# sim_run <log> <seconds> <pattern> <monkeydo arguments>: runs a program until its output matches.
# 0: matched. 1: no new output for that many seconds. 2: there is no simulator (any more).
sim_run() {
    local log="$1" limit="$2" pattern="$3" pid result=1 end size=0 now
    shift 3
    monkeydo "$@" > "$log" 2>&1 &
    pid=$!
    end=$((SECONDS + limit))
    while [ "$SECONDS" -lt "$end" ]; do
        grep -q "$pattern" "$log" && { result=0; break; }
        if grep -q "Unable to connect to simulator" "$log" || [ -z "$(sim_pid)" ]; then
            result=2
            break
        fi
        now="$(wc -c < "$log")"
        [ "$now" != "$size" ] && { size="$now"; end=$((SECONDS + limit)); }
        sleep 0.2
    done
    pkill -P "$pid" 2>/dev/null
    kill "$pid" 2>/dev/null
    wait "$pid" 2>/dev/null
    return "$result"
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    [ $# -gt 0 ] || { sed -n '2,11p' "$0" | cut -c3-; exit 2; }
    trap sim_release EXIT
    sim_acquire || exit 1
    "$@" <&0 &
    child=$!
    trap 'kill "$child" 2>/dev/null' INT TERM
    wait "$child"
    exit $?
fi
