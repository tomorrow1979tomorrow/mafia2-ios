
#!/bin/sh
# Mafia II: Ghidra analysis, C generation and native iOS compilation.
# Every major stage has a timestamp, duration and explicit result.

set -eu

cd "$(dirname "$0")/.."

GAME=${1:?game folder required}
PHYSX=${2:?physx folder required}
P=${3:-ios}

DATA=${MAFIA2RE_DATA:-$HOME/mafia2-re-data}
PY=$DATA/venv/bin/python

timestamp() {
    date '+%Y-%m-%d %H:%M:%S %Z'
}

run_step() {
    label=$1
    shift

    start=$(date +%s)

    echo ""
    echo "[$(timestamp)] [STEP START] $label"

    if "$@"; then
        elapsed=$(( $(date +%s) - start ))
        echo "[$(timestamp)] [STEP DONE] $label elapsed=${elapsed}s"
    else
        rc=$?
        elapsed=$(( $(date +%s) - start ))
        echo "[$(timestamp)] [STEP FAILED] $label exit=$rc elapsed=${elapsed}s"
        return "$rc"
    fi
}

if [ ! -f "$GAME/pc/mafia2.exe" ]; then
    echo "[ERROR] Missing $GAME/pc/mafia2.exe"
    exit 1
fi

if [ ! -x "$PY" ]; then
    echo "[ERROR] Python environment not found: $PY"
    exit 1
fi

have=$(shasum -a 256 "$GAME/pc/mafia2.exe" | cut -d' ' -f1)
profile=$(awk -v h="$have" '$1 == h {print $2}' re/builds.txt)

case "$profile" in
    gog|gog-galaxy)
        ;;
    steam-classic)
        [ "${STEAM_ANALYSIS:-0}" = 1 ] || {
            echo "Steam Classic build requires STEAM_ANALYSIS=1"
            exit 1
        }
        echo "Steam Classic analysis only: runtime DRM is not emulated."
        ;;
    *)
        echo "Unknown Mafia II build: $have"
        exit 1
        ;;
esac

echo "[$(timestamp)] [INFO] Game profile=$profile"
echo "[$(timestamp)] [INFO] SHA256=$have"

export MAFIA2RE_EXE="$GAME/pc/mafia2.exe"
export MAFIA2RE_PHYSXCORE="$PHYSX/PhysXCore_283.dll"

for n in nxcooking:NxCooking_283 apex_release:APEX_release apex_clothing:APEX_Clothing apex_destructible:APEX_Destructible \
         apex_emitter:APEX_Emitter apex_iofx:APEX_IOFX apex_particles:APEX_Particles; do

    var=$(echo "MAFIA2RE_${n%%:*}" | tr a-z A-Z)
    f=$(ls "$PHYSX" | grep -i "^${n#*:}.dll$" | head -1 || true)

    [ -n "$f" ] && export "$var=$PHYSX/$f"
done

# STEP 1: Ghidra
run_step "Ghidra: EXE and PhysX/APEX exports" \
    sh apple/export-functions.sh "$GAME" "$PHYSX"

# STEP 2: discover extra function entries
for c in game physxcore nxcooking apex_release apex_clothing apex_destructible apex_emitter apex_iofx apex_particles; do

    run_step "Discover additional entries: $c" \
        env RECOMP_CONFIG="tools/recomp/$c.py" \
        "$PY" -I third_party/x86recomp/tools/data_entries.py
done

# STEP 3: generate C code
mkdir -p build/recomp/all

run_step "Generate recompiled C sources (pass 1)" \
    env PATH="$DATA/venv/bin:$PATH" sh tools/regen_main.sh

run_step "Generate recompiled C sources (pass 2)" \
    env PATH="$DATA/venv/bin:$PATH" sh tools/regen_main.sh

run_step "Generate extra C sources" \
    env PATH="$DATA/venv/bin:$PATH" sh tools/regen_extra.sh

# STEP 4: native compilation
run_step "Build native libraries for $P" \
    make -C src/native PLATFORM="$P" \
    DXVK="$DATA/src/dxvk" \
    -j"$(sysctl -n hw.ncpu)"

echo ""
echo "[$(timestamp)] [BUILD DONE] build/$P"
