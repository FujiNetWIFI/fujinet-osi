#!/usr/bin/env bash
# desktop.sh [STEPS] -- the cross-check on a second emulator: FujiNet Go OSI's
# headless runner (its own 6502 and card model, the FujiNet in the same process)
# boots the disk through CONFIG and runs tests/desktop/STEPS.steps (default smoke),
# with the same private TNFS, HTTP and FTP servers in a network namespace.
# osi_headless steps: wait "TEXT" SECS (wall clock), type, key, sleep, dump, pass;
# and "slowtype TEXT", which this script turns into a step a key, pausing round
# the shifted ones (the runner's paste can drop SHIFT at OS-65D's keyboard scan).
#
#   OSI   the desktop's tree (default ~/Workspace/fujinet-go-osi-desktop, built in
#         build-gnome)
#   DISK  drive A (default build/os65d33-fujinet.65d)
set -euo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
NAME=${1:-smoke}
OSI=${OSI:-$HOME/Workspace/fujinet-go-osi-desktop}
RUNNER=${RUNNER:-$OSI/build-gnome/core/tests/osi_headless}
FNLIB=${FNLIB:-$OSI/tools/fujinet/work/out/libfujinet.so}
DISK=$(realpath -m "${DISK:-$HERE/build/os65d33-fujinet.65d}")
STEPS=$HERE/tests/desktop/$NAME.steps
[ -x "$RUNNER" ] && [ -f "$STEPS" ] && [ -f "$DISK" ] || {
    echo "desktop.sh: need $RUNNER, $STEPS, $DISK" >&2; exit 2; }
OUT=$HERE/build/desktop/$NAME
rm -rf "$OUT"
mkdir -p "$OUT/data/fujinet/SD" "$OUT/tnfs" "$OUT/www"
cp "$DISK" "$OUT/os65dfn.65d"
cp -r "$HERE/tests/tnfs/." "$OUT/tnfs/"
cp -r "$HERE/tests/www/." "$OUT/www/"
python3 -I - "$STEPS" "$OUT/steps" <<'PY'
import sys
SHIFTED = set('!"#$%&\'()*=+?<>@^[]\\_')
import os
lines = []
for line in open(sys.argv[1]).read().split("\n"):
    if line.startswith("include "):
        lines += open(os.path.join(os.path.dirname(sys.argv[1]), line[8:].strip())).read().split("\n")
    else:
        lines.append(line)
out = []
for line in lines:
    if not line.startswith("slowtype "):
        out.append(line)
        continue
    text = line[len("slowtype "):].replace("\\r", "\r")
    for char in text:
        if char == "\r":
            out += ["type \\r", "sleep 0.5"]
        elif char in SHIFTED:
            out += ["sleep 0.15", "type " + ("\\\"" if char == '"' else '"%s"' % char), "sleep 0.15"]
        else:
            out.append('type "%s"' % char)
open(sys.argv[2], "w").write("\n".join(out) + "\n")
PY
STEPS=$OUT/steps
export OUT RUNNER FNLIB STEPS HERE
unshare -rn bash -c '
    ip link set lo up
    trap "kill -9 \$(jobs -p) 2>/dev/null; true" EXIT
    /usr/local/sbin/tnfsd -p 16384 "$OUT/tnfs" > "$OUT/tnfsd.log" 2>&1 &
    python3 -I "$HERE/tests/httpd.py" 8070 "$OUT/www" > "$OUT/http.log" 2>&1 &
    SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy timeout -s KILL 900 \
        "$RUNNER" --data "$OUT/data" --fujinet-lib "$FNLIB" --set display_area=2 \
        --set enable_gamepad=0 --set enable_audio=0 --import "$OUT/os65dfn.65d" \
        --steps "$STEPS" > "$OUT/stdout.txt" 2>&1; echo "exit $?" >> "$OUT/stdout.txt"
'
if grep -q "^PASS" "$OUT/stdout.txt"; then
    echo "desktop $NAME: PASS"
    exit 0
fi
echo "desktop $NAME: FAIL ($(grep -m1 '^FAIL' "$OUT/stdout.txt" || tail -1 "$OUT/stdout.txt"); see $OUT/stdout.txt)"
exit 1
