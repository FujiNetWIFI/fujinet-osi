"""Host tests for tools/os65d.py: tracks, the directory, BASIC's tokens, the build.

    python3 -I -m unittest discover -s tests -p 'test_*.py'     (make test)

The tests that need OS-65D itself skip until tools/fetch.sh has fetched it.
"""
import os
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "tools"))
import os65d  # noqa: E402

BASE = os.path.join(HERE, "..", "refs", "c1-os65d.65d")


def blank_disk():
    """40 formatted tracks, a directory with nothing in it."""
    disk = os65d.Disk(bytes(os65d.TRACK * os65d.TRACKS))
    for track in range(1, os65d.TRACKS):
        disk.set_sectors(track, [(1, bytes(os65d.PAGE))])
    free = os65d.FREE_NAME + b"\x00\x00"
    disk.set_sectors(os65d.DIR_TRACK, [(1, free * 32), (2, free * 32)])
    return disk


class Tokens(unittest.TestCase):
    def test_keywords_become_tokens(self):
        self.assertEqual(os65d.tokenize('PRINT "HI"'), bytes([0x97, 0x20]) + b'"HI"')
        self.assertEqual(os65d.tokenize("DISK!\"GO 6400\""), bytes([0x94]) + b'!"GO 6400"')
        self.assertEqual(os65d.tokenize("IFA>1THEN9"),
                         bytes([0x8A]) + b"A" + bytes([0xAA]) + b"1" + bytes([0xA0]) + b"9")

    def test_strings_rem_and_data_stay_text(self):
        self.assertEqual(os65d.tokenize('A$="PRINT"'), b"A$" + bytes([0xAB]) + b'"PRINT"')
        self.assertEqual(os65d.tokenize("REM PRINT IT"), bytes([0x8E]) + b" PRINT IT")
        self.assertEqual(os65d.tokenize("DATA TO,ON:PRINT"),
                         bytes([0x83]) + b" TO,ON:" + bytes([0x97]))

    def test_lower_case_keywords(self):
        self.assertEqual(os65d.tokenize("print x"), bytes([0x97]) + b" x")

    def test_round_trip(self):
        for text in ('PRINT "HELLO";A$;LEN(A$)', "FORI=1TO10STEP2:NEXT", "X=PEEK(8960)/2",
                     'DISK!"NOPEN 1,U$,4,0"', "ONSGOSUB1000,2000"):
            self.assertEqual(os65d.detokenize(os65d.tokenize(text)), text)


class Programs(unittest.TestCase):
    def test_build_then_parse(self):
        lines = [os65d.parse_text_line('10 PRINT "HI"'), os65d.parse_text_line("20 GOTO 10")]
        blob = os65d.build_program(lines)
        txttab, vartab, tracks, got = os65d.parse_program(blob)
        self.assertEqual(txttab, 0x327F)              # PUT's form: 8 pages down
        self.assertEqual(vartab, os65d.DISK_HEADER + len(blob))
        self.assertEqual(tracks, 1)
        self.assertEqual(got, lines)
        self.assertEqual(blob[5], 0)                  # the byte at $3A7E

    def test_links_loop_is_an_error(self):
        blob = bytearray(os65d.build_program([os65d.parse_text_line("10 END")]))
        blob[6:8] = bytes([0x7F, 0x32])               # line 10 links to itself
        with self.assertRaises(os65d.DiskError):
            os65d.parse_program(bytes(blob))


class Tracks(unittest.TestCase):
    def test_sectors_round_trip(self):
        disk = blank_disk()
        data = bytes(range(256)) * 3
        disk.set_sectors(20, [(1, data), (2, bytes(256))])
        self.assertEqual(disk.sectors(20), [(1, 3, data), (2, 1, bytes(256))])
        self.assertEqual(disk.track(20)[:4], bytes([0x43, 0x57, 0x20, 0x58]))

    def test_track_too_full(self):
        disk = blank_disk()
        with self.assertRaises(os65d.DiskError):
            disk.set_sectors(5, [(1, bytes(2048)), (2, bytes(256))])

    def test_directory_and_files(self):
        disk = blank_disk()
        disk.set_entry(3, "HELLO", 31, 32)
        self.assertEqual(disk.directory(), [(3, "HELLO", 31, 32)])
        last = disk.write_tracks(31, bytes([7]) * 2500)
        self.assertEqual(last, 32)
        self.assertEqual(disk.read_file("HELLO"), bytes([7]) * 2500 + bytes(60))
        disk.set_entry(3, None)
        self.assertEqual(disk.directory(), [])


@unittest.skipUnless(os.path.exists(BASE), "tools/fetch.sh first")
class OnTheRealDisk(unittest.TestCase):
    def setUp(self):
        self.disk = os65d.Disk.load(BASE)

    def test_every_program_retokenizes(self):
        for _slot, name, _first, _last in self.disk.directory():
            try:
                lines = os65d.program_from_disk(self.disk, name)[3]
            except os65d.DiskError:
                continue                              # not BASIC (OS65D3, ASAMPL...)
            for number, tokens in lines:
                self.assertEqual(os65d.tokenize(os65d.detokenize(tokens)), tokens,
                                 "%s line %d" % (name, number))

    def test_build(self):
        resident = bytes(range(256)) * 21             # 5376 bytes: 3 tracks
        with tempfile.TemporaryDirectory() as tmp:
            src = os.path.join(tmp, "fujnet.bin")
            out = os.path.join(tmp, "out.65d")
            with open(src, "wb") as dst:
                dst.write(resident)
            args = type("A", (), {"base": BASE, "fujnet": src, "out": out, "first": 37,
                                  "evict": "MODEM,COMPAR"})
            os65d.cmd_build(args)
            disk = os65d.Disk.load(out)
            names = {name: (first, last) for _slot, name, first, last in disk.directory()}
            self.assertEqual(names["FUJNET"], (37, 39))
            self.assertNotIn("MODEM", names)
            self.assertNotIn("COMPAR", names)
            self.assertEqual(disk.read_file("FUJNET")[:len(resident)], resident)
            _txttab, vartab, tracks, lines = os65d.program_from_disk(disk, "BEXEC*")
            self.assertEqual(tracks, 3)
            self.assertLess(vartab + os65d.SHIFT, 0x5200)
            self.assertEqual(lines[0][0], 1)
            self.assertEqual(os65d.detokenize(lines[0][1]),
                             'IFPEEK(8960)>126THENDISK!"CA 6400=37,1":DISK!"GO 6400"')
            stock = os65d.program_from_disk(self.disk, "BEXEC*")[3]
            self.assertEqual(lines[1:], stock)
            # every other file where it was
            for slot, name, first, last in self.disk.directory():
                if name not in ("MODEM", "COMPAR", "BEXEC*"):
                    self.assertEqual(names[name], (first, last))
                    for track in range(first, last + 1):
                        if track != os65d.DIR_TRACK:
                            self.assertEqual(disk.track(track), self.disk.track(track),
                                             "%s track %d" % (name, track))
            args.base = out                           # and not twice
            with self.assertRaises(os65d.DiskError):
                os65d.cmd_build(args)


if __name__ == "__main__":
    unittest.main()
