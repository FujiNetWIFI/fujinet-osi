#!/usr/bin/env bash
# run-all.sh [SCENARIO...] -- every scenario (or those named), four at a time.
cd "$(dirname "$0")/.."
LIST=("$@")
[ ${#LIST[@]} -gt 0 ] || LIST=($(ls tests/scenarios/*.steps | xargs -n1 basename | sed 's/\.steps$//' | grep -v '^dbg$'))
mkdir -p build/run
: > build/run/summary.txt
printf '%s\n' "${LIST[@]}" | xargs -P 4 -I{} sh -c './tests/rig.sh {} >> build/run/summary.txt 2>/dev/null; true'
sort build/run/summary.txt
! grep -q FAIL build/run/summary.txt
