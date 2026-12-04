# timex-cpm80ds — Timex FDD3000 CP/M 2.2, CBIOS A1.2 "80DS"

A buildable source tree for the TMX Portugal CP/M 2.2 of the Timex
FDD3000, in three configurations from one set of sources:

| config | what | disk | output |
|--------|------|------|--------|
| `a11`  | the original CBIOS A1.1 (3 June 1986), 40 tracks, 1 side | 160 KB | byte-identical to the original system and utilities (`make verify`) |
| `a12`  | **CBIOS A1.2 80DS**: 80 cylinders, 2 sides | 640 KB | new system, utilities and a bootable `cpm80ds.dsk` |
| `a13`  | **CBIOS A1.3**: A1.2 plus 40-track A1.1 disks in any drive | 640 KB / 160 KB | the same, and every tool works with both formats |

No 80-track double-sided CP/M was ever released for the FDD3000. A1.2 is
what the TMX system needs in order to run on one, nothing more: the CCP,
the BDOS, the DRI utilities and SYSGEN are unchanged.

```
make            # build/a11, build/a12, build/a13 and build/EDIT.COM
make verify     # A1.1 == the original, byte for byte
make test       # verify + emulator tests (needs `pip install z80`)
```

You need `z80asm` 1.8 (Bas Wijnen: `brew install z80asm`) and python3.

## Disk format

|                    | A1.1 (cpm40)                 | A1.2 (cpm80ds)                    |
|--------------------|------------------------------|-----------------------------------|
| geometry           | 40 cyl × 1 side × 16 × 256   | 80 cyl × 2 sides × 16 × 256       |
| CP/M track T       | cylinder T                   | cylinder T/2, side T AND 1        |
| system (OFF = 2)   | cylinders 0 and 1            | cylinder 0, side 0 then side 1    |
| block size         | 1 KB (BSH 3, EXM 0)          | 4 KB (BSH 5, BLM 31, EXM 3)       |
| DSM / capacity     | 151 / 152 KB                 | 157 / 632 KB                      |
| directory          | 64 entries, AL0 = F0h        | 128 entries, AL0 = 80h            |
| skew               | 5:1 (SECTBO)                 | same                              |

The track order is the one TOS uses on double-sided media (TOS
`FDC_POSITION`: cylinder = track / 2, side = track AND 1), so a cpm80ds
disk reads in cylinder order and has the same physical layout as a TOS
80-track double-sided disk. With 4 KB blocks DSM stays below 256, so the directory keeps
8-bit block numbers and every allocation vector keeps its size.

Side select is HRD (port E0h) bit 4. It drives the Shugart SIDE1# line,
which is **active low**: 1 = side 0, 0 = side 1. The FD1770 does not
compare the H byte of a sector ID; FORMAT writes H = side anyway.

## What changed, and where

All A1.2 changes are `if NSIDES == 2` / `if REV >= 12` blocks in the
shared sources, so each one is explicit. Everything else is checked
against the original by `make verify`.

**IPL** (`src/ipl.asm`): it loads track 0 and track 1 without a BIOS. On
80DS, track 1 is the other side of cylinder 0, so Step In + HALT becomes
"drop SIDE1#" plus a short settle.

**CBIOS** (`src/cbios.asm`, A1.2 = `Cbios Version A1.2 80DS`)
- `FOLD`, called by `PREPARA` before every seek, turns the CP/M track
  into a cylinder (`BLCYL`) and latches the side, like TOS. `SEEK` goes to
  `BLCYL`.
- `WBOOT` reads sector 0 of track 1 by switching to side 1 instead of
  stepping in.
- DPB from the geometry. The check vectors grow from 16 to 32 bytes. The
  RAM areas still end below 10000h (ERRORD at FFC8h).
- SIOTAB is kept inside one page (CONFIGUR rewrites exactly one sector).
- Fixes in A1.2:
  - `SEEK` ignores TR00. A1.1 treats status bit 2 as an error, so every
    seek *to* cylinder 0 failed 10 times and only the caller's retry
    succeeded. That matters now that both system tracks are on
    cylinder 0.
  - `TXBYTE` restores BC/DE in the right order. A1.1 returns them swapped;
    that was harmless.
- Build-time checks: SIOTAB is within what the IPL loads and within one
  page, the image fits its 2304-byte slot, RAM stays under 64 KB, and
  DSM < 256.

**FORMAT 1.1**
- Formats NCYL × NSIDES side-tracks: side 0 and side 1 of a cylinder,
  then Step In. H = side.
- Verifies all 16 sectors (A1.1 checked 0–9).
- The ID's C byte advances only after a verified track. A1.1 advanced it
  before the verify, so a retried track got the wrong cylinder number.

**BACKUP 1.1**
- Counts CP/M tracks 0–159. It halves them for the track register and
  for seeks, and `SELECT_DRIVE` latches the side of the target track.
- One-drive mode still uses 6-track batches. 160 = 6n + 4, like 40, so it
  takes 27 disk swaps.

**CONFIGUR 1.4**
- Takes SIOTAB's offset and its system sector from the CBIOS label file
  (`build/*/cbios_cb.inc`).

  |                | A1.1                  | A1.2                         |
  |----------------|-----------------------|------------------------------|
  | SIOTAB offset  | WBOOT+06C7h           | WBOOT+06FDh                  |
  | system sector  | track 1 sector 13     | track 1 sector 14            |
  | physical place | cylinder 1            | cylinder 0, side 1           |

- Only immediates change, so no address in the program moves.

**MOVCPM**: the DRI relocator is unchanged. Its module (IPL + CCP + BDOS +
CBIOS for CCP at 0000h, plus the relocation bitmap) is rebuilt by
`tools/mkmovcpm.py` from this build's IPL and CBIOS, each assembled at two
bases one page apart. `MOVCPM 64 *` then reproduces the A1.2 system tracks
exactly. For A1.1 the same procedure reproduces TMX's bitmap bit for bit.

**SYSGEN, CCP, BDOS**: unchanged. SYSGEN only calls the BIOS (SETTRK 0
and 1), and the CBIOS decides where those tracks are.

## A1.3: 80DS and 40-track disks together

A1.3 (`config/a13`, `MIXED = 1`) is A1.2 that also reads, writes, formats,
copies and boots 40-track single-sided A1.1 disks, in any drive, mixed
freely: an 80DS disk in A: and an A1.1 disk in B:, or the other way round.

**Telling them apart.** When the BDOS logs a drive in (SELDSK with E bit
0 = 0), the CBIOS (`DETECT`) restores the head and issues Read Address
on cylinder 0:

- side 0 must answer with an ID, or there is no usable disk: SELDSK
  returns 0 and the BDOS says `Select` (an empty drive no longer hangs);
- side 1 answers with H = 1 only on an 80DS disk. A 40-track disk has
  no IDs there; in a single-sided drive side 0 answers instead, with
  H = 0.

The drive's DPH then points at the 80DS DPB or at `DPB40` (the A1.1 one),
and `PREPARA` maps the CP/M track for that drive: cylinder T/2, side T
AND 1, or cylinder T, side 0. Every wait in `DETECT` is polled with a
time limit, so no command waits for the index pulse of an empty drive.
Read Address is used rather than a seek with verify to a cylinder only
80-track disks have, because some FD1770 cores do not verify seeks (the
Spectrum Next one verifies nothing: a seek to cylinder 44 of a 40-track
disk reports success there, while Read Address reports Record Not Found).

**What else changes** (all in `if MIXED` blocks):
- **IPL**: after track 0 it does a Read Address on side 1: H = 1 means
  80DS (track 1 is side 1), else step to cylinder 1 as A1.1. It loads 31
  sectors, the whole CBIOS image, because A1.3 needs all of it.
- **CBIOS**: `WBOOT` runs `DETECT` on A: first, so a disk of the other
  format put in A: before ^C loads correctly. The sign-on moved into the
  sector buffer (printed before the first disk access), and the
  allocation vectors are sized from DSM, to make room: the RAM areas end
  at FFFDh.
- **FORMAT 1.2** asks for 40 or 80 tracks. The 40-track format also
  blanks side 1 of cylinder 0, where IDs left by an earlier 80DS format
  would make the disk look like 80DS.
- **BACKUP 1.2** and **CONFIGUR 1.5** log the disk in through the BDOS
  and read the format from its DPB (DSM 151 or 157): BACKUP copies 40 or
  160 tracks (7 or 27 swaps on one drive; format the destination the
  same way first), CONFIGUR writes SIOTAB's sector to cylinder 1 or to
  cylinder 0 side 1.
- **SYSGEN** writes every sector as a directory write (C = 1), so the
  CBIOS writes it at once. Otherwise the last system sector stays in the
  CBIOS buffer and the warm boot that ends SYSGEN drops it; A1.1 and A1.2
  lose it too, but there it holds only padding, while in A1.3 it holds
  the end of the sign-on.

A1.1 cannot read 80DS disks, so an 80DS disk is for A1.2 or A1.3
systems only.

## EDIT

`build/EDIT.COM` (`src/edit.asm`, on the A1.2 and A1.3 disks) is a small
full-screen editor with WordStar keys, for the Terminal 3000 and other
VT52 terminals: `EDIT name.typ` (64 columns) or `EDIT name.typ /80`.
`^J` shows the keys. The file is held in memory in a gap buffer (up to
about 48 KB of text); saving keeps the old file as `name.BAK`. The screen is
drawn into a buffer and only the changes are sent, with the terminal's
own scrolling (LF at the bottom row, ESC I at the top); drawing stops as
soon as a key is waiting. The terminal codes, rows and columns are in a
patch area at 0103h. It uses the BIOS console directly, so it does not
depend on the disk format or the configuration.

## Layout

```
config/a11|a12|a13/        the three configurations (config.inc:
                           geometry, revision, MIXED)
include/cpm_equs.inc       hardware, memory map, derived DPB values
src/                       ipl, cbios (+ A1.1 RAM residue), ccp, bdos,
                           sysgen, format, backup, configur, movcpm,
                           edit
tools/mkmovcpm.py          MOVCPM module + relocation bitmap
tools/mkdisk.py            bootable EDSK: system tracks + files
tools/dsk.py, cpmfs.py     EDSK and CP/M filesystem (cpm40, cpm80ds)
tools/fdd3000emu.py        FDD3000 emulator for the tests (Z80, FD1770,
                           HRD latch; console trapped at the BIOS)
tests/                     test_emu_a11 (original disk), test_a11_build,
                           test_a12 (80DS), test_a13 (80DS + 40-track),
                           test_edit (EDIT)
ref/                       original binaries + CBIOS.MAC (TMX source)
build/<cfg>/               system.bin, *.COM, cpm40.dsk / cpm80ds.dsk,
                           *.lbl, cbios_cb.inc, movcpm_module.bin
build/EDIT.COM             the editor (+ edit.lbl)
```

## Tests

`make test` runs these on the emulator, with the real IPL, CCP, BDOS and
CBIOS of each build:

- **The original A1.1 disk** (needs an image of the original TMX boot
  disk: `make test CPM_REF_DISK=/path/to/disk.dsk`, skipped otherwise): DIR, STAT, SAVE/ERA, FORMAT, SYSGEN, PIP,
  BACKUP (including write protect), CONFIGUR, MOVCPM. 31 checks.
- **The A1.1 build's disk**: 4 checks.
- **The A1.2 disk**, 45 checks:
  - cold boot (IPL reads cylinder 0 on both sides, never steps), and
    `STAT DSK:` reporting 632 KB, 128 entries and 4 KB blocks;
  - the disk filled through SAVE until "NO SPACE", with writes on both
    sides up to cylinder 79, and every file read back byte-identical by
    `cpmfs`;
  - the ^C warm boot path (side 1 sector 0), with the CCP restored;
  - FORMAT (80 × 2 × 16 sectors, C = cylinder, H = side), SYSGEN plus a
    boot from the new disk, and PIP;
  - two-drive and one-drive BACKUP, with identical copies;
  - CONFIGUR writing exactly one sector at cylinder 0 / side 1 / R 14,
    and the disk still booting;
  - MOVCPM 64 * equal to the system tracks, then SYSGEN and a boot.
- **The A1.3 disk**, 60 checks, with A1.1 disks (`build/a11/cpm40.dsk`)
  next to it:
  - cold boot (IPL: side 1 has IDs with H = 1, 31 sectors, no step);
  - a 40-track disk in B:: DIR equal to `cpmfs` (cpm40), STAT 152 KB and
    64 entries while A: stays 632 KB, SAVE and PIP both ways
    byte-identical, writes only on side 0 below cylinder 40;
  - disk changes in B: (80DS, then 40-track again, each after ^C), an
    empty drive (one `Select` error, back to A>), then a disk put in;
  - detection with an FD1770 whose seeks never fail verification (as on
    the Spectrum Next core), and in a single-sided drive;
  - FORMAT 40 over an 80DS disk (side 1 of cylinder 0 left without IDs),
    SYSGEN onto it, booting it (IPL steps to cylinder 1), warm boot on
    it, then an 80DS disk swapped into A: and ^C;
  - CONFIGUR on both formats (cylinder 1, or cylinder 0 side 1), FORMAT
    80 × 2;
  - BACKUP of a 40-track disk on two drives and on one (7 swaps), and of
    an 80DS disk;
  - MOVCPM 64 * equal to the A1.3 system tracks.
- **EDIT**: typing, saving (CR LF, ^Z, `.BAK`), moving and scrolling,
  find, the edit keys, long lines and tabs with the horizontal offset, 64
  and 80 columns, a file too big for memory, a full disk, the help
  screen, and 400 steps of random keys. After every step the screen of a
  model of the Terminal 3000 must show exactly the editor's text, cursor
  and status line.

A1.3 has also been run in Fuse (the TC3256/FDD3000 fork): an A1.1 disk
in B: under an 80DS A:, and a 40-track A1.3 disk booting.

## Using it on real hardware (untested)

Everything above runs on the emulator; none of it has been on a real
FDD3000 yet. To try it:

- Fit the FDD3000 with an **80-track double-sided** drive (720 KB class,
  double density: 16 × 256 per track is the 3" format at 80 tracks). The
  12 ms step rate of the original code works and is just slow.
- Write `build/a12/cpm80ds.dsk` (EDSK) to a disk with an HxC, Greaseweazle
  or similar, and boot it. A1.2's FORMAT and SYSGEN can make further
  disks.
- A1.2: all four drives use the same DPB. An A1.2 system cannot read
  A1.1 (40-track) disks, and A1.1 cannot read cpm80ds disks. A1.3
  (`build/a13/cpm80ds.dsk`) reads both, in 40- and 80-track drives alike.

## License and third-party material

The build system, the A1.2 and A1.3 changes, EDIT, the tools (`tools/`)
and the tests are released under the MIT license (`LICENSE`).

The tree also contains, as original binaries in `ref/` and as
reassembled source in `src/`, material by others, which keeps its
original copyright notices:

- **Digital Research**: the CCP, BDOS, SYSGEN and MOVCPM relocator and
  the CP/M 2.2 utilities (PIP, STAT, ED, ASM, DDT, DUMP, LOAD, SUBMIT,
  XSUB). CP/M 2.2 has been freely redistributable since the 2001
  permission granted by Lineo (Caldera), successor to Digital Research.
- **TMX Portugal**: the original CBIOS A1.1 (`ref/CBIOS.MAC`), the IPL,
  FORMAT, BACKUP and CONFIGUR. TMX Portugal no longer exists; this
  material is published with the blessing of its former engineers.

The A1.2 "80DS" configuration is an unofficial derivative: TMX Portugal
never released an 80-track CP/M for the FDD3000.
