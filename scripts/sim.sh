#!/bin/bash
# Connect IQ simulators for everybody. Two runs on one simulator close it on each other, so every
# user takes a place in a queue that all checkouts, worktrees and projects of this Mac share; first
# come, first served. There are SIM_SLOTS places (default 2, at most 4), each with its own simulator,
# port, settings and watch storage.
#
#   scripts/sim.sh <command> [args]    wait for all places, run the command, let the next one go.
#                                      Alone on the Mac: the command may open, close and use the
#                                      simulator as it likes. A script in it that uses sim.sh
#                                      keeps the place.
#   source scripts/sim.sh              the functions below, for scripts. After sim_acquire they
#                                      act on the script's own simulator only; without it (from a
#                                      command inside sim.sh) on the one ordinary simulator.
#
# A place whose process has ended (also with kill -9) is skipped. Waiting ends after SIM_WAIT seconds
# (default 2400). SIM_SLOTS=1 allows one run at a time.
#
# A script that called sim_acquire may rely on these, and on nothing else in this file but the
# functions named above:
#   SIM_SLOT       1 to 4, the number of its place (for a port or a folder of its own)
#   SIM_OWNER      set inside a place: a script that would start several runs in places of their
#                  own checks it and runs them one after the other, or it would wait for itself
#   sim_pid        the process id of its simulator, empty when none runs
#   watch storage  $SIM_QUEUE/slot$SIM_SLOT/tmp/com.garmin.connectiq/GARMIN (SIM_QUEUE: default below)
#   CIQ_LOG.YML    in APPS/LOGS under the watch storage
# SIM_SETTINGS="Language=7 UseHttpsRequirements=0" sets lines in the place's own copy of
# simulator.ini at every sim_start. Nobody has to edit the real one, which other runs read.
#
# Another project copies this file as it is, and every project on this Mac should have the same
# version: an older copy closes every simulator, not just its own. A test script sources it and uses
# sim_acquire, sim_start, sim_run, sim_stop and sim_release. A tool with its own way of opening and
# closing the simulator runs inside "sim.sh <command>". The SDK is the one from the SDK manager, or
# set SDK (or CIQ_SDK). The folder name in /tmp is historical: all copies must use the same one.

SIM_QUEUE="${SIM_QUEUE:-/tmp/nextset-simulator-$(id -u)}"
SIM_WAIT="${SIM_WAIT:-2400}"
SIM_SLOTS="${SIM_SLOTS:-2}"
[ "$SIM_SLOTS" -le 4 ] || SIM_SLOTS=4
SIM_GARMIN="$HOME/Library/Application Support/Garmin/ConnectIQ"
SDK="${SDK:-${CIQ_SDK:-$(cat "$SIM_GARMIN/current-sdk.cfg" 2>/dev/null)}}"
SDK="${SDK%/}"
SIM_TICKET=""
# The folder of this script's own simulator, empty for the ordinary one. A child script has its
# parent's place.
SIM_DIR=""
case "${SIM_OWNER:+${SIM_SLOT:-}}" in [1-4]) SIM_DIR="$SIM_QUEUE/slot$SIM_SLOT" ;; esac

# Process id and start time: a process id alone can be reused by another program.
_sim_id() { echo "$1 $(LC_ALL=C ps -o lstart= -p "$1" 2>/dev/null)"; }
_sim_alive() { [ -n "$1" ] && [ "$(_sim_id "${1%% *}")" = "$1" ] && [ "$1" != "${1%% *} " ]; }
_sim_name() { ps -o command= -p "${1%% *}" 2>/dev/null | cut -c1-80; }
# The first place keeps the file name of the one-simulator version of this script.
_sim_lock() { [ "$1" = 1 ] && echo "$SIM_QUEUE/lock" || echo "$SIM_QUEUE/lock$1"; }
_sim_holder() { readlink "$(_sim_lock "$1")" 2>/dev/null; }

# The place's folder: its own home (settings), TMPDIR (watch storage) and a monkeydo that talks to
# its own simulator. Without that, monkeydo takes the first simulator that answers on any port.
_sim_use() {
    export SIM_SLOT="$1"
    SIM_DIR="$SIM_QUEUE/slot$1"
    local ci="$SIM_DIR/home/Library/Application Support/Garmin/ConnectIQ" item
    mkdir -p "$ci" "$SIM_DIR/tmp" "$SIM_DIR/mb" || return 1
    for item in Devices Fonts Sdks; do ln -sfn "$SIM_GARMIN/$item" "$ci/$item"; done
    cp "$SDK/bin/monkeydo" "$SIM_DIR/mb/monkeydo"
    ln -sfn "$SDK/bin/monkeybrains.jar" "$SIM_DIR/mb/monkeybrains.jar"
    cat > "$SIM_DIR/mb/shell" <<SHIM
#!/bin/bash
# Points monkeydo at this place's simulator, whatever port it asks for.
port="\$(cat "$SIM_DIR/port" 2>/dev/null)"
args=()
for a in "\$@"; do
    case "\$a" in --transport_args=*) [ -n "\$port" ] && a="--transport_args=127.0.0.1:\$port" ;; esac
    args+=("\$a")
done
exec "$SDK/bin/shell" "\${args[@]}"
SHIM
    chmod +x "$SIM_DIR/mb/shell"
    case ":$PATH:" in *":$SIM_DIR/mb:"*) ;; *) export PATH="$SIM_DIR/mb:$PATH" ;; esac
}

# _sim_wait <places wanted> <places there are>: waits in line, then holds them (their numbers in
# SIM_GOT) until sim_release.
_sim_wait() {
    local need="$1" slots="$2" me holder first file n told="" busy since=$SECONDS
    mkdir -p "$SIM_QUEUE" || return 1
    me="$(_sim_id $$)"
    SIM_GOT=""
    SIM_TICKET="$SIM_QUEUE/$(date +%s)-$(printf %06d $$).ticket"
    echo "$me" > "$SIM_TICKET.new" && mv "$SIM_TICKET.new" "$SIM_TICKET" || return 1
    while :; do
        first=""
        for file in "$SIM_QUEUE"/*.ticket; do
            _sim_alive "$(cat "$file" 2>/dev/null)" && { first="$file"; break; }
            rm -f "$file"
        done
        busy=""
        for ((n = 1; n <= slots; n++)); do
            holder="$(_sim_holder $n)"
            [ "$holder" = "$me" ] && continue
            if [ "$first" = "$SIM_TICKET" ]; then
                # Only the first in line clears a lock its owner left behind, so nobody clears a new one.
                [ -n "$holder" ] && ! _sim_alive "$holder" && rm -f "$(_sim_lock $n)"
                if ln -s "$me" "$(_sim_lock $n)" 2>/dev/null; then
                    SIM_GOT="$SIM_GOT $n"
                    [ "$(echo $SIM_GOT | wc -w)" -ge "$need" ] && break
                    continue
                fi
            fi
            [ -n "$holder" ] && busy="$holder"
        done
        if [ "$(echo $SIM_GOT | wc -w)" -ge "$need" ]; then
            rm -f "$SIM_TICKET"
            SIM_TICKET=""
            export SIM_OWNER="$me"
            [ -n "$told" ] && echo "simulator free after $((SECONDS - since)) s" >&2
            return 0
        fi
        if [ "$told" != "$busy" ] && [ -n "$busy" ]; then
            echo "waiting for the simulator, in use by: $(_sim_name "$busy") (${busy%% *})" >&2
            told="$busy"
        fi
        if [ $((SECONDS - since)) -ge "$SIM_WAIT" ]; then
            echo "no simulator within $SIM_WAIT s, still in use by: $(_sim_name "$busy")" >&2
            sim_release
            return 1
        fi
        sleep 1
    done
}

# All places, and the ordinary simulator. The idle ones of the places are closed, so that a command
# that opens "the simulator" does not get one of them.
_sim_acquire_all() {
    local n
    _sim_wait 4 4 || return 1
    for n in 1 2 3 4; do
        [ -d "$SIM_QUEUE/slot$n" ] && SIM_DIR="$SIM_QUEUE/slot$n" sim_stop
    done
    SIM_DIR=""
    export SIM_SLOT=all
}

# Waits for our turn. 0: a place is ours until sim_release.
sim_acquire() {
    local held="${SIM_SLOT:-1}"
    [ "$held" = all ] && held=1
    if [ -n "${SIM_OWNER:-}" ] && [ "$(_sim_holder $held)" = "$SIM_OWNER" ] && _sim_alive "$SIM_OWNER"; then
        # Inside a command all places are held, so the first one is free for this script.
        _sim_use "$held"
        return
    fi
    _sim_wait 1 "$SIM_SLOTS" || return 1
    _sim_use ${SIM_GOT# }
}

# Lets the next one go. Does nothing when the place belongs to a script around this one.
sim_release() {
    local n me
    [ -n "$SIM_TICKET" ] && rm -f "$SIM_TICKET" "$SIM_TICKET.new"
    me="$(_sim_id $$)"
    for n in 1 2 3 4; do
        [ "$(_sim_holder $n)" = "$me" ] && rm -f "$(_sim_lock $n)"
    done
    return 0
}

# Found by the program file: "pgrep -f" also finds shells that only mention the simulator.
_sim_all() { ps -axo pid=,comm= | awk '/ConnectIQ\.app\/Contents\/MacOS\/simulator$/ {print $1}'; }

# This script's simulator, if it runs.
sim_pid() {
    local pid
    [ -n "$SIM_DIR" ] || { _sim_all; return; }
    pid="$(cat "$SIM_DIR/pid" 2>/dev/null)"
    [ -n "$pid" ] || return 0
    case "$(ps -o comm= -p "$pid" 2>/dev/null)" in */ConnectIQ.app/Contents/MacOS/simulator) echo "$pid" ;; esac
}

# A place's simulator holds a lock file in its home, which also finds one whose pid was never written.
_sim_mine() {
    [ -n "$SIM_DIR" ] || { _sim_all; return; }
    { sim_pid; lsof -t "$SIM_DIR/home/Sim-$(id -un)" 2>/dev/null; } | sort -u
}

sim_stop() {
    local i pids
    pkill -f "^[^ ]*java .*MonkeyDoDeux${SIM_DIR:+.* -s $SIM_DIR/mb/shell}" 2>/dev/null
    for ((i = 0; i < 40; i++)); do
        pids="$(_sim_mine)"
        [ -z "$pids" ] && { [ -n "$SIM_DIR" ] && rm -f "$SIM_DIR/pid" "$SIM_DIR/port"; return 0; }
        # Asked twice nicely, then not any more.
        case "$i" in 0|10) kill $pids 2>/dev/null ;; 20) kill -9 $pids 2>/dev/null ;; esac
        sleep 0.25
    done
    return 1
}

_sim_open() {
    [ -n "$SIM_DIR" ] || { open -g "$SDK/bin/ConnectIQ.app"; return; }
    rm -f "$SIM_DIR/home/Sim-$(id -un)"
    # Copied each time: a caller may have edited the real settings for this run.
    cp "$SIM_GARMIN/simulator.ini" "$SIM_GARMIN/current-sdk.cfg" \
        "$SIM_DIR/home/Library/Application Support/Garmin/ConnectIQ/" 2>/dev/null
    local ini="$SIM_DIR/home/Library/Application Support/Garmin/ConnectIQ/simulator.ini" line
    for line in ${SIM_SETTINGS:-}; do
        { grep -v "^${line%%=*}=" "$ini"; echo "$line"; } > "$ini.new" 2>/dev/null
        mv "$ini.new" "$ini"
    done
    open -g -n --env HOME="$SIM_DIR/home" --env CFFIXED_USER_HOME="$SIM_DIR/home" \
        --env TMPDIR="$SIM_DIR/tmp/" "$SDK/bin/ConnectIQ.app"
}

# A fresh simulator that accepts programs. Opening it while the old one is still closing gets lost,
# so this waits for the old one to end and for the new one to listen (ports 1234 and up).
sim_start() {
    local try i pid port
    for try in 1 2 3; do
        sim_stop
        sleep 0.5
        _sim_open
        for ((i = 0; i < 60; i++)); do
            pid="$(_sim_mine | head -1)"
            if [ -n "$pid" ]; then
                [ -n "$SIM_DIR" ] && echo "$pid" > "$SIM_DIR/pid"
                port="$(lsof -nP -a -p "$pid" -iTCP -sTCP:LISTEN 2>/dev/null | sed -n 's/.*:\(123[0-9]\) (LISTEN).*/\1/p' | head -1)"
                if [ -n "$port" ]; then
                    [ -n "$SIM_DIR" ] && echo "$port" > "$SIM_DIR/port"
                    sleep 1
                    return 0
                fi
            elif [ "$i" -ge 20 ]; then
                break
            fi
            sleep 0.25
        done
        echo "simulator did not start, try $try" >&2
    done
    return 1
}

# sim_run <log> <seconds> <pattern> <monkeydo arguments>: runs a program until its output matches.
# 0: matched. 1: no new output for that many seconds. 2: there is no simulator (any more).
sim_run() {
    local log="$1" limit="$2" pattern="$3" pid result=1 end size=0 now monkeydo="$SDK/bin/monkeydo"
    shift 3
    [ -n "$SIM_DIR" ] && monkeydo="$SIM_DIR/mb/monkeydo"
    "$monkeydo" "$@" > "$log" 2>&1 &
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
    [ $# -gt 0 ] || { sed -n '2,/^$/p' "$0" | cut -c3-; exit 2; }
    trap sim_release EXIT
    # Inside another sim.sh the place is there already.
    held="${SIM_SLOT:-1}"
    [ "$held" = all ] && held=1
    if [ -z "${SIM_OWNER:-}" ] || [ "$(_sim_holder $held)" != "$SIM_OWNER" ] || ! _sim_alive "$SIM_OWNER"; then
        _sim_acquire_all || exit 1
    fi
    "$@" <&0 &
    child=$!
    trap 'kill "$child" 2>/dev/null' INT TERM
    wait "$child"
    exit $?
fi
