# FujiNet BASIC for OS-65D

The Apple II FujiNet BASIC extension's network commands for OSI's OS-65D V3.3, the
OS-65D way: DOS commands sent from BASIC with `DISK!"..."` or typed at the `A*`
prompt, OS-65D's `ERR #` errors (TRAP catches them), and the FujiNet printer as
OS-65D's printer, device 4.

```
10 U$="N:HTTPS://ICANHAZIP.COM/"
20 DISK!"NOPEN 1,U$,4,0"
30 DISK!"NSTATUS 1,BW,CN,ER"
40 IF BW=0 AND CN=1 THEN 30
50 DISK!"NREAD 1,A$,BW"
60 PRINT "MY IP IS ";A$
70 DISK!"NCLOSE 1"
```

## What it needs

- A Challenger 1P or Superboard II with the FujiNet card, its 24K of RAM on (32K in all).
- OS-65D V3.3. V3.2 and earlier are refused at install.

## Building

```
tools/fetch.sh     # the OS-65D V3.3 C1P disk and the reference disassemblies, into refs/
make               # build/fujnet.bin and build/os65d33-fujinet.65d
make test          # host tests for tools/os65d.py
```

`build/os65d33-fujinet.65d` is OS-65D V3.3 for the C1P ("Tutorial disk five") with
FujiNet BASIC on board: the resident `FUJNET` on tracks 37-39 in place of `MODEM` and
`COMPAR`, and a first line in `BEXEC*` that loads it at boot:

```
1 IFPEEK(8960)>126THENDISK!"CA 6400=37,1":DISK!"GO 6400"
```

To add it to your own system disk, copy `FUJNET`'s three tracks to three free ones and
put that line first in your `BEXEC*`, with your first track in place of `37` (the
installer loads the two after it itself). The test on `PEEK(8960)` installs it once,
and only with 32K.

Install takes $6400-$7FFF: the top of memory goes to $63FF (`PEEK(8960)` is 99), as
`CHANGE` would set it. BASIC keeps about 10.6K for programs.

Install also fits OS-65D to the C1P's TV. V3.3's screen driver comes set for a C2/C4
64-column monitor, so on a C1P every line is cut at both edges and most fall below the
picture. Install sets its window to what the TV shows, 24 by 24, or 48 by 12 when
CONFIG saved that layout, and points its ESC CTRL+T / CTRL+U mode switches (BEXEC*
clears the screen with one) at the C1P's $D800 instead of the C4's $DE00. A driver
that isn't stock V3.3's is left alone.

## Commands

From BASIC, a command is a `DISK!` string, as OS-65D's own are: `DISK!"NCLOSE 1"`.
At the `A*` prompt (after `EXIT`; `RE B` goes back) it is typed bare, on a line of up
to 64 characters. Names are whole words, in either case.

| Command | Does |
|---|---|
| `NOPEN ch,spec,mode,trans` | open channel `ch` (1-7) to `spec` |
| `NCLOSE ch` | close it |
| `NSTATUS ch,bw,conn,err` | bytes waiting, connected (0/1), error (1 good, 136 end) into three variables |
| `NREAD ch,v$,n` | up to `n` (1-255) bytes into `v$`: what was there, no more |
| `NWRITE ch,data$,n` | the first `n` bytes of `data$` |
| `NJSONPARSE ch` | parse the channel's JSON |
| `NJSONQUERY ch,v$,query` | one value by path (`/main/temp`, `/results/0/name`); "" if none |
| `NACCEPT ch` | take the caller on a listening TCP channel (`N:TCP://:6502/`) |
| `NLOGIN ch,user,pass` | credentials for the channel's next open |
| `NHTTPMODE ch,mode` | 0 body, 1 collect headers, 2 read headers, 3 set headers, 4 POST data |
| `NCD spec` | the filesystem commands' prefix (`N:TNFS://HOST/DIR/`, `N:..`) |
| `NCAT [spec]`, `NDIR [spec]` | a directory, as OS-65D's DIR lists one, in 24 columns |
| `NCATALOG [spec]` | the FujiNet's long listing, as it comes |
| `NMKDIR spec`, `NRMDIR spec`, `NDEL spec` | make or remove a directory, delete a file |
| `NTYPE spec` | a text file to the screen; CTRL+C stops it |
| `NTRANS ch,n` | the translation `NTYPE` opens with (nothing is sent) |
| `NSAVE spec`, `NPUT spec` | the program in memory, in the bytes `PUT` writes |
| `NLOAD spec` | a program from `NSAVE` (or one `PUT` wrote, copied off a disk); direct mode or `A*` only |

Directories end in `/`: `NCAT N:TNFS://HOST/GAMES/`. With no spec, `NCAT` lists the
`NCD` prefix.

### Arguments

- A number is any BASIC expression: `NREAD C,A$,LEN(F$)-3`. At `A*`, digits.
- A variable to set may be an integer or an array element: `NSTATUS 1,BW%,CN,ER(1)`.
- A string is a quoted literal, any string expression when it has a `$` outside quotes
  (`U$`, `"N:HTTP://"+H$+"/"`), or else the text as it stands, case kept:
  `NOPEN 1,N:TNFS://HOST/README.TXT,4,0`. A spec with a comma goes in a variable.
- `DISK!` takes an expression too: `DISK!"NTYPE "+L$`.
- `@` at BASIC's input line deletes the line typed so far, so a spec with a login
  in it is built with `CHR$(64)`: `U$="N:HTTP://USER:PASS"+CHR$(64)+"HOST/"`.

### Channels

Channels 1-7 are the FujiNet's network units N1-N7. N8 is the filesystem commands'
own (the Apple extension's channel 0): `NCD`, `NCAT`, `NDIR`, `NCATALOG`, `NMKDIR`,
`NRMDIR`, `NDEL`, `NTYPE`, `NLOAD`, `NSAVE`, `NPUT` all run there, so the `NCD` prefix
holds for all of them and none of your channels is borrowed. `NLOGIN 0,...` and
`NTRANS 0,...` are for N8.

### Modes and translation

| Mode | | Trans | |
|---|---|---|---|
| 4 | read | 0 | none |
| 6 | directory | 1 | CR |
| 8 | write | 2 | LF |
| 12 | read/write | 3 | CR LF |
| 13 | HTTP POST | 4 | PETSCII |

Translation turns the network's line ends into the FujiNet's for this machine, CR LF,
which is what OS-65D's screen and printer want: `PRINT A$` shows the lines.

## The printer

Device 4, OS-65D's line printer, is the FujiNet's printer: `PRINT #4`, `LIST #4`,
`DISK!"IO ,08"` (everything) and `DISK!"IO ,0A"` (the screen too). A line goes when
its LF comes, or at 64 characters; it lands in the FujiNet's printer as CP/M's
output does. A printer turned off in the FujiNet's settings never answers: the first
line waits about half a minute, then device 4's output is dropped.

## Errors

| Message | Means |
|---|---|
| ` ERR #7 ERROR` | bad arguments; `NLOAD` in a program; a variable at `A*` |
| ` ERR #8 ERROR` | a channel or number out of range |
| ` ERR #C ERROR` | not found (the open was refused with 170) |
| ` ERR #E ERROR` | the FujiNet refused |
| ` ERR #F ERROR` | no FujiNet answered (after about half a minute) |
| `?SN`, `?TM`, `?FC`, `?OM` | BASIC's own, from an argument (or `NLOAD` too big) |

`TRAP` catches them all. `PEEK(25603)` is the last `ERR` number and `PEEK(25604)` the
FujiNet's last status error code. Trouble on an open channel doesn't stop the program:
it is in `NSTATUS`'s error, as on the Apple II.

## Not quite the Apple II

- `DISK!"..."` and the `A*` prompt, not `PRINT CHR$(4)` and `]`.
- Channels 1-7, not 1-15 (the FujiNet has 8 units; N8 is the filesystem's).
- `NCAT` is OS-65D DIR's layout in 24 columns; `NCATALOG` is the FujiNet's long one.
- The printer is device 4, not `CALL 32771` / `CALL 32774`.
- `NLOGIN`'s credentials reach FTP, SMB, SFTP, NFS, S3, IMAPS and SSH. HTTP Basic takes
  them in the URL (`USER:PASS@HOST`): today's firmware doesn't use `NLOGIN` for HTTP.

## Tests

`tests/rig.sh SCENARIO` runs `tests/scenarios/SCENARIO.steps` on MAME's Challenger 1P
with the FujiNet card (`c1pfn`, from fujinet-firmware's `pico/osic1p/emu`), a private
fujinet-pc, TNFS, HTTP and FTP servers, all in a network namespace of their own.
`tests/run-all.sh` runs them all (`ASYNC=1`: the card's link in real time, as on
hardware). `tests/desktop.sh` runs a smoke test and a listing on FujiNet Go OSI's
headless runner, a second emulator with the card's own link code.

| Scenario | |
|---|---|
| boot | install, memory top, the hook |
| screen, screen48 | OS-65D in the TV's 24x24 picture; in 48x12 when CONFIG saved it |
| http, write | the fetch loop; `NREAD` counts; a 255-byte `NWRITE` in two packets |
| json | `NJSONPARSE`, `NJSONQUERY` by variable and literal, an array, a miss |
| fs | `NCD`, `NMKDIR`, `NRMDIR`, `NDEL`, `NCAT`, `NDIR`, `NCATALOG` |
| ntype, ctrlc | `NTYPE` of LF and CR LF text, `NTRANS`, not found; CTRL+C |
| prog | `NSAVE`/`NPUT`/`NLOAD`, a `PUT`-made file, too big, not found, in a program |
| accept, login | a TCP echo server; `NLOGIN` to FTP; HTTP headers and POST; a URL login |
| expr | expressions, integer and array variables, case kept, a lower-case name |
| errors | every error, `TRAP`, the `PEEK`s |
| printer, noprinter | device 4; with the printer off |
| nofujinet | `ERR #F` when the FujiNet goes away |
| astar | the `A*` prompt: long lines, `NSAVE`/`NLOAD`, the stack, `RE B` |
| stock, copier | OS-65D's DIR, with `FUJNET` in it; COPIER's prompts (the A* line input it shares) |

## Sources

- `src/fujnet.s` and its includes: the resident (ca65).
- `tools/os65d.py`: .65d tracks and directory, OS-65D BASIC tokens, the disk build.
- Addresses are from Ed's disassemblies of OS-65D V3.3 and its BASIC (Mark's Lab,
  `tools/fetch.sh`); the Apple II extension is fujinet-nhandler's `apple2`.

GPL-3.0-or-later. The OSI disk and the disassemblies keep their owners' copyrights and
are not in this repository.
