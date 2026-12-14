
#!/bin/sh
# Live Ghidra analysis for Mafia II and PhysX/APEX.
# Output is streamed to GitHub Actions and saved in build/ghidra/.
# A heartbeat is printed every 60 seconds.
# Usage: apple/export-functions.sh <game dir> <physx dir>

set -u

cd "$(dirname "$0")/.."
ROOT=$(pwd)

GAME=${1:-$HOME/mafia2-re-data/game}
PHYSX=${2:-$HOME/mafia2-re-data/physx}
DATA=${MAFIA2RE_DATA:-$HOME/mafia2-re-data}
GHIDRA=${GHIDRA_HOME:-$(ls -d "$DATA"/tools/ghidra_*_PUBLIC 2>/dev/null | tail -1)}

MAX_PARALLEL=${GHIDRA_MAX_PARALLEL:-1}
EXE_MEMORY=${GHIDRA_EXE_MEMORY:-8G}
DLL_MEMORY=${GHIDRA_DLL_MEMORY:-3G}

case "$MAX_PARALLEL" in
    ''|*[!0-9]*)
        echo "[ERROR] GHIDRA_MAX_PARALLEL must be an integer"
        exit 2
        ;;
esac

if [ "$MAX_PARALLEL" -lt 1 ]; then
    echo "[ERROR] GHIDRA_MAX_PARALLEL must be at least 1"
    exit 2
fi

mkdir -p build/ghidra

timestamp() {
    date '+%Y-%m-%d %H:%M:%S %Z'
}

one() {
    image=$1
    csv=$2
    memory=$3

    name=$(basename "$image")
    log="build/ghidra/$name.log"

    if [ -s "$csv" ]; then
        lines=$(wc -l < "$csv" | tr -d '[:space:]')
        echo "[$(timestamp)] [SKIP] $name: existing CSV, $lines lines"
        return 0
    fi

    if [ ! -f "$image" ]; then
        echo "[$(timestamp)] [ERROR] Input not found: $image"
        return 1
    fi

    if [ -z "$GHIDRA" ] || [ ! -x "$GHIDRA/support/analyzeHeadless" ]; then
        echo "[$(timestamp)] [ERROR] Ghidra launcher not found: $GHIDRA"
        return 1
    fi

    if [ ! -f "$ROOT/tools/ghidra/ExportFunctions.java" ]; then
        echo "[$(timestamp)] [ERROR] ExportFunctions.java is missing"
        return 1
    fi

    mkdir -p "$(dirname "$csv")" "build/ghidra/p_$name"
    : > "$log"

    start=$(date +%s)

    echo ""
    echo "[$(timestamp)] [START] $name"
    echo "[$(timestamp)] [INFO] Input: $image"
    echo "[$(timestamp)] [INFO] CSV: $csv"
    echo "[$(timestamp)] [INFO] Memory limit: $memory"
    echo "[$(timestamp)] [INFO] Log: $log"

    # Stream the log to Actions and keep the complete file.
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

    # Heartbeat every 60 seconds while Ghidra is running.
    while kill -0 "$ghidra_pid" 2>/dev/null; do
        sleep 60

        proc_stat=$(ps -p "$ghidra_pid" -o stat= 2>/dev/null |
            tr -d '[:space:]' || true)

        case "$proc_stat" in
            ""|Z*) break ;;
        esac

        elapsed=$(( $(date +%s) - start ))
        log_bytes=$(wc -c < "$log" | tr -d '[:space:]')
        log_lines=$(wc -l < "$log" | tr -d '[:space:]')
        growth=$((log_bytes - last_bytes))

        proc_info=$(ps -p "$ghidra_pid" \
            -o %cpu= -o rss= -o etime= -o stat= 2>/dev/null |
            tr '\n' ' ' || true)

        if [ "$growth" -gt 0 ]; then
            activity="log_growth=${growth}B/60s"
        else
            activity="no_log_growth_for_60s; process_still_alive"
        fi

        echo "[$(timestamp)] [HEARTBEAT] $name elapsed=${elapsed}s lines=${log_lines} bytes=${log_bytes} $activity process='${proc_info}'"

        last_bytes=$log_bytes
    done

    wait "$ghidra_pid"
    ghidra_status=$?

    kill "$tail_pid" 2>/dev/null || true
    wait "$tail_pid" 2>/dev/null || true

    elapsed=$(( $(date +%s) - start ))

    if [ "$ghidra_status" -eq 0 ] && [ -s "$csv" ]; then
        lines=$(wc -l < "$csv" | tr -d '[:space:]')

        if [ "$lines" -lt 2 ]; then
            echo "[$(timestamp)] [FAILED] $name: CSV has no function rows"
            return 1
        fi

        count=$((lines - 1))
        bytes=$(wc -c < "$csv" | tr -d '[:space:]')

        echo "[$(timestamp)] [DONE] $name functions=$count csv_bytes=$bytes elapsed=${elapsed}s"
        return 0
    fi

    echo "[$(timestamp)] [FAILED] $name exit=$ghidra_status elapsed=${elapsed}s"
    echo "[$(timestamp)] [FAILED] Last 80 lines of $log:"
    tail -n 80 "$log" 2>/dev/null || true

    return 1
}

images="physxcore:PhysXCore_283 nxcooking:NxCooking_283 apex_release:APEX_release apex_clothing:APEX_Clothing apex_destructible:APEX_Destructible apex_emitter:APEX_Emitter apex_iofx:APEX_IOFX apex_particles:APEX_Particles"

status=0

if [ "$MAX_PARALLEL" -eq 1 ]; then

    echo "[$(timestamp)] [CONFIG] Sequential Ghidra processing"
    echo "[$(timestamp)] [CONFIG] EXE memory=$EXE_MEMORY DLL memory=$DLL_MEMORY"

    one "$GAME/pc/mafia2.exe" re/decomp/functions.csv "$EXE_MEMORY" || status=1

    for i in $images; do
        one "$PHYSX/${i#*:}.dll" \
            "re/decomp/${i%%:*}/functions.csv" \
            "$DLL_MEMORY" || status=1
    done

else

    echo "[$(timestamp)] [CONFIG] Maximum parallel jobs=$MAX_PARALLEL"

    pids=""

    one "$GAME/pc/mafia2.exe" re/decomp/functions.csv "$EXE_MEMORY" &
    pids="$pids $!"

    for i in $images; do
        while [ "$(jobs -p | wc -l)" -ge "$MAX_PARALLEL" ]; do
            sleep 2
        done

        one "$PHYSX/${i#*:}.dll" \
            "re/decomp/${i%%:*}/functions.csv" \
            "$DLL_MEMORY" &

        pids="$pids $!"
    done

    for pid in $pids; do
        if ! wait "$pid"; then
            echo "[$(timestamp)] [ERROR] Worker PID $pid failed"
            status=1
        fi
    done
fi

if [ "$status" -ne 0 ]; then
    echo "[$(timestamp)] [ERROR] One or more Ghidra exports failed."
    exit 1
fi

echo "[$(timestamp)] [DONE] All Ghidra exports completed successfully."
