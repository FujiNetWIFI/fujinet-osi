#!/usr/bin/env bash
# rig.sh SCENARIO [--keep] -- a scenario on OS-65D with FujiNet BASIC, in MAME's
# Challenger 1P with the FujiNet card (c1pfn, from fujinet-firmware's
# pico/osic1p/emu), against a private fujinet-pc, TNFS server, HTTP server and TCP
# helper and FTP server, all in a network namespace of their own: nothing outside is reachable,
# and nothing outside is disturbed (another fujinet-pc on 1960 is fine).
#
# SCENARIO is tests/scenarios/SCENARIO.steps (c1pbasic.lua's steps; "include FILE"
# takes tests/scenarios/FILE). Its header lines:
#   ; timeout SECS          wall clock for the run (default 180)
#   ; disk B FILE           drive B: tests/FILE (or an absolute path), read/write
#   ; tcp PORT TEXT         after the scenario starts, connect to 127.0.0.1:PORT every
#                           second until it answers, send TEXT\r, keep what comes back
#                           in OUT/tcp.txt
#   ; realtime              the machine's own speed (default: as fast as it goes)
#   ; noprinter             fujinet-pc's printer off
#   ; async                 always as ASYNC=1 (a reply that never comes needs it)
#   ; prefs N               the card's saved screen settings (CONFIG's): 1 = 48x12
#   ; nofujinet             no fujinet-pc at all (the card's pipe answers nobody)
#   ; after COMMAND         a shell check in OUT once MAME is done (all must pass)
# A step "signal stopfujinet" kills fujinet-pc there and then (no FujiNet answers).
# The run's files land in build/run/SCENARIO: mame.log (the verdict), fujinet.log,
# tnfs/ (the TNFS root after the run), print/ (the printer's output).
#
#   DISK    drive A (default build/os65d33-fujinet.65d)
#   OSIC1P  fujinet-firmware's pico/osic1p (default ~/Workspace/fn-osic1p/pico/osic1p)
#   MAME    a build with c1pfn (default ~/Workspace/mame-osi)
#   ROMS    MAME's ROMs (default ~/Workspace/mame/roms)
#   FNPC    a fujinet-pc RS232 build with osic1pFuji (default ~/Workspace/fnpc-osic1p)
#   ASYNC=1 emulated time runs on while the card waits for fujinet-pc (as hardware's
#           does), not frozen; the run's directory gets an -async suffix
set -euo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
NAME=${1:?usage: rig.sh SCENARIO [--keep]}
KEEP=${2:-}
OSIC1P=${OSIC1P:-$HOME/Workspace/fn-osic1p/pico/osic1p}
MAME=${MAME:-$HOME/Workspace/mame-osi}
ROMS=${ROMS:-$HOME/Workspace/mame/roms}
FNPC=${FNPC:-$HOME/Workspace/fnpc-osic1p}
DISK=$(realpath -m "${DISK:-$HERE/build/os65d33-fujinet.65d}")
SCEN=$HERE/tests/scenarios/$NAME.steps
[ -f "$SCEN" ] || { echo "rig.sh: no $SCEN" >&2; exit 2; }
[ -f "$DISK" ] || { echo "rig.sh: no $DISK (make)" >&2; exit 2; }
PREFS=; TIMEOUT=180; THROTTLE=-nothrottle; TCPPORT=; TCPTEXT=; PRINTER=1; FUJINET=1; DISKB=
AFTER=()
while read -r semi key rest; do
    [ "$semi" = ";" ] || continue
    case $key in
    timeout) TIMEOUT=$rest ;;
    realtime) THROTTLE=-throttle ;;
    tcp) TCPPORT=${rest%% *}; TCPTEXT=${rest#* } ;;
    noprinter) PRINTER=0 ;;
    async) ASYNC=1 ;;
    prefs) PREFS=$rest ;;
    nofujinet) FUJINET=0 ;;
    disk) DISKB=${rest#B } ;;
    after) AFTER+=("$rest") ;;
    esac
done < "$SCEN"

OUT=$HERE/build/run/$NAME${ASYNC:+-async}
rm -rf "$OUT"
mkdir -p "$OUT/fn/SD/run" "$OUT/tnfs" "$OUT/www" "$OUT/cfg" "$OUT/nvram"

# fujinet-pc: its own config, its data from the build, our disks on its SD
cp "$FNPC/fnconfig.ini" "$OUT/fn/"
sed -i "s/^printer_enabled=.*/printer_enabled=$PRINTER/" "$OUT/fn/fnconfig.ini"
ln -s "$FNPC/data" "$OUT/fn/data"
cp "$DISK" "$OUT/fn/SD/run/a.65d"
MOUNTS=("0=/run/a.65d:rw")
if [ -n "$DISKB" ]; then
    case $DISKB in /*) ;; *) DISKB=$HERE/tests/$DISKB ;; esac
    cp "$DISKB" "$OUT/fn/SD/run/b.65d"
    MOUNTS+=("1=/run/b.65d:rw")
fi
cp -r "$HERE/tests/tnfs/." "$OUT/tnfs/"
# the card's settings live in MAME's nvram: all its switches saved, then the prefs
if [ -n "$PREFS" ]; then
    mkdir -p "$OUT/nvram/c1pfn"
    printf "$(printf '\\x0f\\x%02x' "$PREFS")" > "$OUT/nvram/c1pfn/fujinet"
fi
# a program as PUT wrote it on the OS-65D disk, for NLOAD
if [ -f "$HERE/refs/c1-os65d.65d" ]; then
    python3 -I "$HERE/tools/os65d.py" netfile "$HERE/refs/c1-os65d.65d" DIR "$OUT/tnfs/DIRPU.BAS"
fi
cp -r "$HERE/tests/www/." "$OUT/www/"

# the steps: the card's switches (RAM and floppy on), then the scenario's
STEPS=$OUT/steps
{
    echo 'config :fujinet:SWITCHES "FujiNet 24K RAM" 1'
    echo 'config :fujinet:SWITCHES "FujiNet floppy" 2'
    echo 'config :CLOCK "CPU clock" 0'
    awk -v dir="$HERE/tests/scenarios" -v out="$OUT" '
        $1 == "include" { while ((getline line < (dir "/" $2)) > 0) print line; next }
        { gsub("@/", out "/"); print }' "$SCEN"
} > "$STEPS"

export OUT OSIC1P MAME ROMS FNPC STEPS TIMEOUT THROTTLE TCPPORT TCPTEXT FUJINET HERE ASYNC
export MOUNTS_LIST="${MOUNTS[*]}"
unshare -rn bash -c '
    set -u
    ip link set lo up
    trap "kill -9 \$(jobs -p) 2>/dev/null; true" EXIT
    /usr/local/sbin/tnfsd -p 16384 "$OUT/tnfs" > "$OUT/tnfsd.log" 2>&1 &
    python3 -I "$HERE/tests/httpd.py" 8070 "$OUT/www" > "$OUT/http.log" 2>&1 &
    python3 -I "$HERE/tests/ftpd.py" 2121 "$OUT/www" > "$OUT/ftp.log" 2>&1 &
    if [ "$FUJINET" = 1 ]; then
        (cd "$OUT/fn" && exec "$FNPC/fujinet" -u http://127.0.0.1:8060 -c fnconfig.ini -s SD) \
            > "$OUT/fujinet.log" 2>&1 &
        FNPID=$!
        ( while [ ! -e "$OUT/stopfujinet" ]; do sleep 0.05; done; kill -9 $FNPID ) &
        for i in $(seq 100); do ss -ltn | grep -q "127.0.0.1:1960 " && break; sleep 0.2; done
        FUJINET_TCP=127.0.0.1:1960 python3 -I "$OSIC1P/../common/tools/fnmount.py" --clear \
            $MOUNTS_LIST > "$OUT/mount.log" 2>&1
    fi
    if [ -n "$TCPPORT" ]; then
        python3 -I "$HERE/tests/tcpcall.py" "$TCPPORT" "$TCPTEXT" "$OUT/tcp.txt" \
            > "$OUT/tcpcall.log" 2>&1 &
    fi
    [ -n "${ASYNC:-}" ] && export FUJINET_ASYNC=1
    FUJINET_TCP=127.0.0.1:1960 C1P_STEPS="$STEPS" C1P_OUT="$OUT" timeout -s KILL "$TIMEOUT" \
        "$MAME/osi" c1pfn -rompath "$ROMS" -skip_gameinfo -video none -sound none -ram 8k \
        "$THROTTLE" -autoboot_script "$HERE/tests/c1pbasic.lua" -cfg_directory "$OUT/cfg" \
        -nvram_directory "$OUT/nvram" > "$OUT/mame.log" 2>&1 || true
'
# what the printer printed, and the TNFS root as the run left it
mkdir -p "$OUT/print"
find "$OUT/fn" -maxdepth 3 -newer "$STEPS" -type f \( -iname "*print*" -o -iname "*.pdf" \
    -o -iname "*.txt" \) -exec cp {} "$OUT/print/" \; 2>/dev/null || true

TAG=$NAME${ASYNC:+ (async)}
if grep -q "^VERDICT PASS" "$OUT/mame.log"; then
    for check in "${AFTER[@]}"; do
        if ! (cd "$OUT" && bash -c "$check") > "$OUT/after.log" 2>&1; then
            echo "$TAG: FAIL (after: $check)"
            exit 1
        fi
    done
    echo "$TAG: PASS"
    exit 0
fi
echo "$TAG: FAIL ($(grep '^VERDICT' "$OUT/mame.log" || echo 'no verdict'); see $OUT/mame.log)"
exit 1
