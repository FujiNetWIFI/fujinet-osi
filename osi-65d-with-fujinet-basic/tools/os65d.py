#!/usr/bin/env python3
"""os65d.py -- OS-65D V3.3 disks (.65d) and BASIC programs, for FujiNet BASIC.

A .65d holds 40 tracks of 2304 bytes: what the 610's ACIA reads from the index on,
packed. Track 0 is the boot track (load address, page count, code). Every other
OS-65D track starts 43 57 <track in BCD> 58, then its sectors one after another:
76 <sector> <pages> <pages * 256 bytes> 47 53. The directory is track 12, sectors
1 and 2: 64 entries of a 6-character name and the first and last track in BCD,
"######" when free. A BASIC program is one 8-page sector a track, as PUT writes it:
a 6-byte header (TXTTAB, VARTAB, the track count, 0) and the lines, with every
address 8 pages below where they run ($327F on disk, $3A7F in memory).

    os65d.py dir DISK                   the directory
    os65d.py list DISK NAME             a BASIC program as text
    os65d.py netfile DISK NAME OUT      a BASIC program as NSAVE/NPUT write it
    os65d.py tokenize OUT [LINE...]     a program from text lines (stdin without
                                        LINEs), as NSAVE writes it
    os65d.py build BASE FUJNET OUT [--first T] [--evict NAME,...]
        FUJNET (the resident, linked at $6400) on tracks T.. (default 37) in place
        of the evicted files (default MODEM,COMPAR), named FUJNET, and BEXEC*'s
        first line loading it.
"""
import argparse
import sys

TRACK = 2304
TRACKS = 40
PAGE = 256
SECTOR_PAGES = 8
DIR_TRACK = 12
FREE_NAME = b"######"
SHIFT = 0x800            # PUT stores a program 8 pages below where it runs
DISK_HEADER = 0x3279     # the header's address on disk (memory: $3A79)
MEM_HEADER = DISK_HEADER + SHIFT
TRACKS_LIMIT_PAGE = 0x3A  # PUT: tracks = (VARTAB high - $3A) / 8 + 1

# OS-65D V3.3 BASIC's keyword table ($0284), token $80 up. LIST, NEW and ATN are
# disabled in memory until BEXEC*'s UNLOCK (ATN until ATNENB), not on disk.
KEYWORDS = [
    "END", "FOR", "NEXT", "DATA", "INPUT", "DIM", "READ", "LET", "GOTO", "RUN",
    "IF", "RESTORE", "GOSUB", "RETURN", "REM", "STOP", "ON", "EDIT", "TRAP", "EXIT",
    "DISK", "DEF", "POKE", "PRINT", "CONT", "LIST", "CLEAR", "NEW", "TAB(", "TO",
    "FN", "SPC(", "THEN", "NOT", "STEP", "+", "-", "*", "/", "^",
    "AND", "OR", ">", "=", "<", "SGN", "INT", "ABS", "USR", "FRE",
    "POS", "SQR", "RND", "LOG", "EXP", "COS", "SIN", "TAN", "ATN", "PEEK",
    "LEN", "STR$", "VAL", "ASC", "CHR$", "LEFT$", "RIGHT$", "MID$",
]
TOK_DATA = 0x83
TOK_REM = 0x8E
TOK_PRINT = 0x97


def bcd(value):
    return (value // 10) << 4 | value % 10


def unbcd(value):
    return (value >> 4) * 10 + (value & 15)


class DiskError(Exception):
    pass


class Disk:
    def __init__(self, data):
        if len(data) != TRACK * TRACKS:
            raise DiskError("a .65d is %d bytes, not %d" % (TRACK * TRACKS, len(data)))
        self.data = bytearray(data)

    @classmethod
    def load(cls, path):
        with open(path, "rb") as src:
            return cls(src.read())

    def save(self, path):
        with open(path, "wb") as dst:
            dst.write(self.data)

    def track(self, num):
        return bytes(self.data[num * TRACK:(num + 1) * TRACK])

    def sectors(self, num):
        """[(sector, pages, data)] of an OS-65D track (not track 0)."""
        raw = self.track(num)
        start = raw.find(bytes([0x43, 0x57, bcd(num), 0x58]))
        if start < 0:
            raise DiskError("track %d has no header" % num)
        pos = start + 4
        found = []
        while pos + 3 <= len(raw) and raw[pos] == 0x76:
            sec, pages = raw[pos + 1], raw[pos + 2]
            end = pos + 3 + pages * PAGE
            if not 1 <= pages <= SECTOR_PAGES or raw[end:end + 2] != b"\x47\x53":
                break
            found.append((sec, pages, raw[pos + 3:end]))
            pos = end + 2
        return found

    def sector(self, num, sec):
        for got, _pages, data in self.sectors(num):
            if got == sec:
                return data
        raise DiskError("track %d has no sector %d" % (num, sec))

    def set_sectors(self, num, sectors):
        """Rewrite track num with [(sector, data)], data whole pages."""
        body = bytearray([0x43, 0x57, bcd(num), 0x58])
        for sec, data in sectors:
            if not data or len(data) % PAGE or len(data) > SECTOR_PAGES * PAGE:
                raise DiskError("sector %d: %d bytes" % (sec, len(data)))
            body += bytes([0x76, sec, len(data) // PAGE]) + data + b"\x47\x53"
        if len(body) > TRACK:
            raise DiskError("track %d: %d bytes" % (num, len(body)))
        self.data[num * TRACK:(num + 1) * TRACK] = body + bytes(TRACK - len(body))

    def directory(self):
        """[(slot, name, first, last)] of the used entries."""
        entries = []
        raw = self.sector(DIR_TRACK, 1) + self.sector(DIR_TRACK, 2)
        for slot in range(len(raw) // 8):
            entry = raw[slot * 8:slot * 8 + 8]
            if entry[:6] != FREE_NAME:
                entries.append((slot, entry[:6].decode("latin-1").rstrip(),
                                unbcd(entry[6]), unbcd(entry[7])))
        return entries

    def set_entry(self, slot, name, first=0, last=0):
        """Slot to name (None: free)."""
        sectors = {sec: bytearray(data) for sec, _pages, data in self.sectors(DIR_TRACK)}
        sec = 1 + slot // 32
        off = (slot % 32) * 8
        if name is None:
            sectors[sec][off:off + 8] = FREE_NAME + b"\x00\x00"
        else:
            sectors[sec][off:off + 8] = name.ljust(6).encode("latin-1")[:6] + bytes([bcd(first), bcd(last)])
        self.set_sectors(DIR_TRACK, [(sec_num, bytes(data)) for sec_num, data in sorted(sectors.items())])

    def find(self, name):
        for slot, got, first, last in self.directory():
            if got == name:
                return slot, first, last
        raise DiskError("no %s on the disk" % name)

    def read_file(self, name):
        """A file's sectors, track after track, concatenated."""
        _slot, first, last = self.find(name)
        return b"".join(data for track in range(first, last + 1)
                        for _sec, _pages, data in self.sectors(track))

    def write_tracks(self, first, data):
        """data from track first on, one sector of up to 8 pages a track. The last
        track's sector is as short as the data allows. Returns the last track."""
        chunk = SECTOR_PAGES * PAGE
        tracks = max(1, -(-len(data) // chunk))
        for index in range(tracks):
            part = data[index * chunk:(index + 1) * chunk]
            part += bytes(-len(part) % PAGE)
            self.set_sectors(first + index, [(1, part)])
        return first + tracks - 1


# ---- BASIC programs ----------------------------------------------------------

def parse_program(blob, base=DISK_HEADER):
    """(txttab, vartab, tracks, [(number, tokens)]) of a program's bytes from its
    header on. Addresses are as stored (disk: $327F up)."""
    txttab = blob[0] | blob[1] << 8
    vartab = blob[2] | blob[3] << 8
    tracks = blob[4]
    lines = []
    addr = txttab
    seen = set()
    while True:
        off = addr - base
        if off < 6 or off + 2 > len(blob):
            raise DiskError("line link $%04X outside the program" % addr)
        link = blob[off] | blob[off + 1] << 8
        if link == 0:
            break
        if link in seen or link <= addr:
            raise DiskError("line links loop at $%04X" % addr)
        seen.add(link)
        number = blob[off + 2] | blob[off + 3] << 8
        end = blob.index(0, off + 4)
        lines.append((number, bytes(blob[off + 4:end])))
        addr = link
    return txttab, vartab, tracks, lines


def build_program(lines, base=DISK_HEADER):
    """A program's bytes from its header to VARTAB, addresses for base."""
    text = bytearray()
    addr = base + 6
    for number, tokens in lines:
        link = addr + 4 + len(tokens) + 1
        text += bytes([link & 255, link >> 8, number & 255, number >> 8]) + tokens + b"\x00"
        addr = link
    text += b"\x00\x00"
    # VARTAB a byte past the end link, as most of the disk's own programs have it
    # (NEW adds 2 with the carry as it happens to be)
    vartab = base + 6 + len(text) + 1
    mem_vartab = vartab - base + MEM_HEADER
    tracks = ((mem_vartab >> 8) - TRACKS_LIMIT_PAGE) // 8 + 1
    txttab = base + 6
    header = bytes([txttab & 255, txttab >> 8, vartab & 255, vartab >> 8, tracks, 0])
    return header + bytes(text) + b"\x00"


def detokenize(tokens):
    out = []
    quoted = False
    for byte in tokens:
        if byte == 0x22:
            quoted = not quoted
        if byte >= 0x80 and not quoted and byte - 0x80 < len(KEYWORDS):
            out.append(KEYWORDS[byte - 0x80])
        else:
            out.append(chr(byte))
    return "".join(out)


def tokenize(text):
    """One line's text (no number) as OS-65D BASIC's cruncher makes it."""
    out = bytearray()
    pos = 0
    mode = None          # '"' in a string, 'R' after REM, 'D' in DATA
    while pos < len(text):
        char = text[pos]
        if mode == '"':
            out.append(ord(char))
            if char == '"':
                mode = None
            pos += 1
            continue
        if mode == "R":
            out.append(ord(char))
            pos += 1
            continue
        if mode == "D":
            out.append(ord(char))
            if char == ":":
                mode = None
            elif char == '"':
                mode = "DQ"
            pos += 1
            continue
        if mode == "DQ":
            out.append(ord(char))
            if char == '"':
                mode = "D"
            pos += 1
            continue
        if char == '"':
            out.append(ord(char))
            mode = '"'
            pos += 1
            continue
        if char == " " or "0" <= char <= ";":
            out.append(ord(char))
            pos += 1
            continue
        if char == "?":
            out.append(TOK_PRINT)
            pos += 1
            continue
        upper = text[pos:].upper()
        for index, word in enumerate(KEYWORDS):
            if upper.startswith(word):
                out.append(0x80 + index)
                pos += len(word)
                if index + 0x80 == TOK_REM:
                    mode = "R"
                elif index + 0x80 == TOK_DATA:
                    mode = "D"
                break
        else:
            out.append(ord(char))
            pos += 1
    return bytes(out)


def parse_text_line(line):
    line = line.strip()
    digits = 0
    while digits < len(line) and line[digits].isdigit():
        digits += 1
    if not digits:
        raise DiskError("no line number: %r" % line)
    return int(line[:digits]), tokenize(line[digits:].lstrip())


def program_from_disk(disk, name):
    blob = disk.read_file(name)
    return parse_program(blob)


# ---- commands ----------------------------------------------------------------

def cmd_dir(args):
    disk = Disk.load(args.disk)
    for _slot, name, first, last in disk.directory():
        print("%-6s %2d-%2d" % (name, first, last))


def cmd_list(args):
    lines = program_from_disk(Disk.load(args.disk), args.name)[3]
    for number, tokens in lines:
        print(number, detokenize(tokens))


def cmd_netfile(args):
    lines = program_from_disk(Disk.load(args.disk), args.name)[3]
    with open(args.out, "wb") as dst:
        dst.write(build_program(lines))


def cmd_tokenize(args):
    texts = args.lines or [text for text in sys.stdin.read().splitlines() if text.strip()]
    lines = sorted(parse_text_line(text) for text in texts)
    with open(args.out, "wb") as dst:
        dst.write(build_program(lines))


LOADER = '%d IFPEEK(8960)>126THENDISK!"CA 6400=%02d,1":DISK!"GO 6400"'


def cmd_build(args):
    disk = Disk.load(args.base)
    with open(args.fujnet, "rb") as src:
        resident = src.read()
    evict = [name for name in args.evict.split(",") if name]
    tracks_needed = max(1, -(-len(resident) // (SECTOR_PAGES * PAGE)))
    first = args.first
    last = first + tracks_needed - 1
    if last >= TRACKS:
        raise DiskError("FUJNET needs tracks %d-%d" % (first, last))
    users = {}
    for slot, name, low, high in disk.directory():
        for track in range(low, high + 1):
            users.setdefault(track, []).append((slot, name))
    for slot, name, _lo, _hi in disk.directory():
        if name in evict:
            disk.set_entry(slot, None)
    for track in range(first, last + 1):
        for _slot, name in users.get(track, []):
            if name not in evict:
                raise DiskError("track %d belongs to %s" % (track, name))
    disk.write_tracks(first, resident)
    used = {entry[0] for entry in disk.directory()}
    free = [slot for slot in range(64) if slot not in used]
    disk.set_entry(free[0], "FUJNET", first, last)

    # BEXEC*: the loader line first, the same tracks as before
    _slot, b_first, b_last = disk.find("BEXEC*")
    _txttab, vartab, tracks, lines = program_from_disk(disk, "BEXEC*")
    if lines and lines[0][0] <= 1:
        raise DiskError("BEXEC* already starts at line %d" % lines[0][0])
    if lines and detokenize(lines[0][1]).startswith("IFPEEK(8960)"):
        raise DiskError("BEXEC* already loads FUJNET")
    new = [parse_text_line(LOADER % (1, first))] + lines
    blob = build_program(new)
    if blob[4] != tracks:
        raise DiskError("BEXEC* would need %d tracks, it has %d" % (blob[4], tracks))
    if disk.write_tracks(b_first, blob + bytes(tracks * SECTOR_PAGES * PAGE - len(blob))) != b_last:
        raise DiskError("BEXEC* moved off its tracks")
    disk.save(args.out)
    print("FUJNET %d bytes on tracks %d-%d; BEXEC* VARTAB $%04X (was $%04X)" %
          (len(resident), first, last, (blob[2] | blob[3] << 8) + SHIFT, vartab + SHIFT))


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    sub = parser.add_subparsers(dest="command", required=True)
    cmd = sub.add_parser("dir")
    cmd.add_argument("disk")
    cmd.set_defaults(func=cmd_dir)
    cmd = sub.add_parser("list")
    cmd.add_argument("disk")
    cmd.add_argument("name")
    cmd.set_defaults(func=cmd_list)
    cmd = sub.add_parser("netfile")
    cmd.add_argument("disk")
    cmd.add_argument("name")
    cmd.add_argument("out")
    cmd.set_defaults(func=cmd_netfile)
    cmd = sub.add_parser("tokenize")
    cmd.add_argument("out")
    cmd.add_argument("lines", nargs="*")
    cmd.set_defaults(func=cmd_tokenize)
    cmd = sub.add_parser("build")
    cmd.add_argument("base")
    cmd.add_argument("fujnet")
    cmd.add_argument("out")
    cmd.add_argument("--first", type=int, default=37)
    cmd.add_argument("--evict", default="MODEM,COMPAR")
    cmd.set_defaults(func=cmd_build)
    args = parser.parse_args()
    try:
        args.func(args)
    except DiskError as err:
        sys.exit("os65d: %s" % err)


if __name__ == "__main__":
    main()
