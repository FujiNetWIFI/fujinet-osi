#!/usr/bin/env bash
# fetch.sh -- what the build and the tests read but this repo doesn't carry,
# into refs/ (git-ignored):
#   refs/c1-os65d.65d   OS-65D V3.3 for the Challenger 1P ("Tutorial disk
#                       five"), the disk the build adds FujiNet BASIC to
#   refs/disasm/        Ed's disassemblies of OS-65D V3.3 and its BASIC, from
#                       Mark's Lab (the addresses in src/ come from them)
# The OSI disks and the disassemblies keep their owners' copyrights; nothing
# here is committed.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p refs/disasm
MIRROR=https://raw.githubusercontent.com/douggilliland/Retro-Computers/master/6502/OSI/OS65D
MARKS=https://osi.marks-lab.com/reference/files

fetch() {
    [ -s "$2" ] && return 0
    curl -sfL -o "$2.part" "$1" || { echo "fetch: $1 failed" >&2; rm -f "$2.part"; exit 1; }
    mv "$2.part" "$2"
}

fetch "$MIRROR/C1-OS65D.65d" refs/c1-os65d.65d
fetch "$MARKS/OS65D-disassembly.zip" refs/disasm/OS65D-disassembly.zip
fetch "$MARKS/BASIC65D-disassembly.zip" refs/disasm/BASIC65D-disassembly.zip
for zip in OS65D BASIC65D; do
    dir=refs/disasm/${zip,,}
    [ -d "$dir" ] && continue
    mkdir -p "$dir"
    # BASIC33.BIN has a bad CRC in the zip; the .ASM files are what we read
    unzip -qo "refs/disasm/$zip-disassembly.zip" -d "$dir" || true
    for f in "$dir"/*.ASM; do
        iconv -f cp1252 -t utf-8 "$f" > "${f%.ASM}.asm"
    done
done
sha256sum refs/c1-os65d.65d
