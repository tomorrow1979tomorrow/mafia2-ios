
#!/bin/sh
# Ghidra function exports for the Mafia II recompiler.
# Each Ghidra log is streamed into GitHub Actions and also saved under build/ghidra/.
# Periodic heartbeats report elapsed time, log growth, and process state.
# Usage: apple/export-functions.sh <game dir> <physx dir>

set -u

cd "$(dirname "$0")/.."
ROOT=$(pwd)

GAME=${1:-$HOME/mafia2-re-data/game}
PHYSX=${2:-$HOME/mafia2-re-data/physx}
DATA=${MAFIA2RE_DATA:-$HOME/mafia2-re-data}
GHIDRA=${GHIDRA_HOME:-$(ls -d "$DATA"/tools/ghidra_*_PUBLIC 2>/dev/null | tail -1)}

export JAVA_HOME=${JAVA_HOME:-$DATA/tools/jdk/Contents/Home}

mkdir -p build/ghidra

timestamp() {
    date '+%Y-%m-%d %H:%M:%S %Z'
}

one() {
    # Arguments: image, csv, memory

    image=$1
    csv=$2
    memory=$3

    name=$(basename "$image")
    log="build/ghidra/$name.log"

    if [ -s "$csv" ]; then
        echo "[$(timestamp)] [SKIP] $name: CSV already exists ($(wc -l < "$csv" | tr -d ' ') lines)"
        return 0
    fi

    if [ ! -x "$GHIDRA/support/analyzeHeadless" ]; then
        echo "[$(timestamp)] [ERROR] Ghidra launcher not found: $GHIDRA/support/analyzeHeadless"
        return 1
    fi

    mkdir -p "$(dirname "$csv")" "build/ghidra/p_$name"

    start=$(date +%s)

    echo ""
    echo "[$(timestamp)] [START] Ghidra analysis: $name"
    echo "[$(timestamp)] [INFO] Input: $image"
    echo "[$(timestamp)] [INFO] Output CSV: $csv"
    echo "[$(timestamp)] [INFO] Java heap limit: $memory"
    echo "[$(timestamp)] [INFO] Full log: $log"

    : > "$log"

    # Stream Ghidra output into Actions while retaining its complete log.
    tail -n +1 -f "$log" &
    tail_pid=$!

    GHIDRA_HEADLESS_MAXMEM=$memory "$GHIDRA/support/analyzeHeadless" \
        "build/ghidra/p_$name" m2 \
        -import "$image" -overwrite \
        -scriptPath "$ROOT/tools/ghidra" \
        -postScript ExportFunctions.java "$ROOT/$csv" \
        -deleteProject \
        > "$log" 2>&1 &

    ghidra_pid=$!

    last_bytes=0

    # Heartbeat every 60 seconds.
    while :; do

        process_state=$(ps -p "$ghidra_pid" -o stat= 2>/dev/null | tr -d '[:space:]' || true)

        case "$process_state" in
            ""|Z*) break ;;
        esac

        sleep 60

        process_state=$(ps -p "$ghidra_pid" -o stat= 2>/dev/null | tr -d '[:space:]' || true)

        case "$process_state" in
            ""|Z*) break ;;
        esac

        now=$(date +%s)
        elapsed=$((now - start))

        log_bytes=$(wc -c < "$log" | tr -d '[:space:]')
        log_lines=$(wc -l < "$log" | tr -d '[:space:]')

        growth=$((log_bytes - last_bytes))

        process_info=$(ps -p "$ghidra_pid" \
            -o %cpu= -o rss= -o etime= 2>/dev/null | tr '\n' ' ' || true)

        if [ "$growth" -gt 0 ]; then
            activity="log grew by $growth bytes in the last 60 seconds"
        else
            activity="no new log bytes in the last 60 seconds; process is still present"
        fi

        echo "[$(timestamp)] [HEARTBEAT] $name | elapsed=${elapsed}s | log=${log_lines} lines/${log_bytes} bytes | $activity | process(state=${process_state}; cpu/rss/etime=${process_info})"

        last_bytes=$log_bytes
    done

    wait "$ghidra_pid"
    ghidra_status=$?

    kill "$tail_pid" 2>/dev/null || true
    wait "$tail_pid" 2>/dev/null || true

    elapsed=$(( $(date +%s) - start ))

    if [ "$ghidra_status" -eq 0 ] && [ -s "$csv" ]; then

        csv_lines=$(wc -l < "$csv" | tr -d '[:space:]')

        if [ "$csv_lines" -lt 2 ]; then
            echo "[$(timestamp)] [ERROR] $name: Ghidra returned success, but CSV has no function rows."
            return 1
        fi

        count=$((csv_lines - 1))

        echo "[$(timestamp)] [DONE] $name | functions=$count | elapsed=${elapsed}s | csv_bytes=$(wc -c < "$csv" | tr -d '[:space:]')"

        return 0
    fi

    echo "[$(timestamp)] [FAILED] $name | analyzeHeadless_exit=$ghidra_status | elapsed=${elapsed}s | expected_csv=$csv"
    echo "[$(timestamp)] [FAILED] Last 80 lines of $log:"
    tail -n 80 "$log" 2>/dev/null || true

    return 1
}

# Keep these two command lines stable:
# build-ios.yml adjusts concurrency and EXE heap limit.
pids=""

one "$GAME/pc/mafia2.exe" re/decomp/functions.csv 10G &
pids="$!"

for i in physxcore:PhysXCore_283 nxcooking:NxCooking_283 apex_release:APEX_release apex_clothing:APEX_Clothing \
         apex_destructible:APEX_Destructible apex_emitter:APEX_Emitter apex_iofx:APEX_IOFX apex_particles:APEX_Particles; do

    while [ "$(jobs -p | wc -l)" -ge 4 ]; do
        sleep 2
    done

    one "$PHYSX/${i#*:}.dll" "re/decomp/${i%%:*}/functions.csv" 3G &
    pids="$pids $!"
done

status=0

for pid in $pids; do
    if wait "$pid"; then
        :
    else
        echo "[$(timestamp)] [ERROR] Ghidra worker PID $pid failed."
        status=1
    fi
done

if [ "$status" -ne 0 ]; then
    echo "[$(timestamp)] [ERROR] One or more Ghidra exports failed. See build/ghidra/*.log."
    exit 1
fi

echo "[$(timestamp)] [DONE] All Ghidra exports completed successfully."
