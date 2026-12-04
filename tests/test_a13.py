#!/usr/bin/env python3
"""Emulator tests of the A1.3 build (80DS + 40-track A1.1 disks).

A1.3 is A1.2 plus 40-track single-sided A1.1 disks in any drive: the
CBIOS finds the format of each disk when the BDOS logs the drive in.
These tests boot build/a13/cpm80ds.dsk on the FDD3000 emulator and mix
it with A1.1 disks (build/a11/cpm40.dsk); tools/cpmfs.py checks every
disk with the geometry it should have.  Exit code 0 = all PASS.
Run `make` first.
"""

import os
import re
import shutil
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, ".."))
sys.path.insert(0, os.path.join(ROOT, "tools"))
import cpmfs        # noqa: E402
import dsk          # noqa: E402
import fdd3000emu   # noqa: E402

BUILD = os.path.join(ROOT, "build", "a13")
DISK = os.path.join(BUILD, "cpm80ds.dsk")
A11_DISK = os.path.join(ROOT, "build", "a11", "cpm40.dsk")
LABELS = os.path.join(BUILD, "cbios.lbl")
SYSTEM = open(os.path.join(BUILD, "system.bin"), "rb").read()
G80 = cpmfs.PRESETS["cpm80ds"]
G40 = cpmfs.PRESETS["cpm40"]
SIGNON = "Cbios Version A1.3 80DS"

results = []


def check(name, cond, detail=""):
    results.append(bool(cond))
    print("%s: %s%s" % ("PASS" if cond else "FAIL", name,
                        (" -- " + str(detail)[-300:]) if detail and not cond else ""))


def machine(drives, **kw):
    m = fdd3000emu.Machine(drives, labels=LABELS, **kw)
    m.boot()
    return m, m.run_until()


def answer(m, keys, max_ticks=2_000_000_000):
    out = ""
    for k in keys:
        m.type(k)
        out = m.run_until(max_ticks=max_ticks)
    return out


def dir_names(text, drive="A"):
    names = set()
    for line in text.replace("\r", "\n").split("\n"):
        if line[:2] != drive + ":":
            continue
        for part in line[2:].split(":"):
            f = part.split()
            if len(f) == 2:
                names.add(f[0] + "." + f[1])
            elif len(f) == 1:
                names.add(f[0])
    return names


def kbytes(out):
    mm = re.search(r"(\d+): Kilobyte Drive\s+Capacity", out)
    return int(mm.group(1)) if mm else None


def pattern(seed, n):
    return bytes(((i * 31 + seed * 17) ^ (i >> 8) ^ seed) & 0xFF for i in range(n))


def writes(m, since=0):
    return [e for e in m.fdc.log[since:] if e[1] & 0xE0 == 0xA0]


def copy(src, tmp, name):
    p = os.path.join(tmp, name)
    shutil.copy(src, p)
    return p


def fs(path, g):
    return cpmfs.CPMFS(dsk.Disk.load(path), g)


def no_unknown(*ms):
    bad = [mm.fdc.unknown for mm in ms if mm.fdc.unknown]
    check("no unknown FDC commands", not bad, bad)


# ---------------------------------------------------------------------
def test_boot_80(tmp):
    a = copy(DISK, tmp, "a80.dsk")
    m, out = machine({0: a})
    check("sign-on: " + SIGNON, SIGNON in out, out)
    check("A> after cold boot", out.rstrip().endswith("A>"), out[-80:])
    ipl = [(e[3], e[4], e[6]) for e in m.fdc.log if e[1] == 0x80][:31]
    want = [(0, 0, r) for r in range(1, 16)] + [(0, 1, r) for r in range(16)]
    check("IPL loaded side 0 sectors 1-15, side 1 sectors 0-15 (31: all of the CBIOS)",
          ipl == want, ipl)
    check("IPL never stepped on an 80DS disk",
          not any(e[1] & 0xE0 == 0x40 for e in m.fdc.log[:45]))
    out = m.run_command("STAT DSK:")
    check("STAT A:DSK: 632 KB (80DS DPB)", kbytes(out) == 632, out)
    out = m.run_command("DIR")
    check("DIR A: == cpmfs ls", dir_names(out) == {n for u, n, s in fs(a, G80).ls()})
    no_unknown(m)
    return a


def test_40_in_b(tmp, a):
    b = copy(A11_DISK, tmp, "b40.dsk")
    m, out = machine({0: a, 1: b})
    out = m.run_command("DIR B:")
    check("DIR B: (40-track A1.1 disk) == cpmfs ls (cpm40)",
          dir_names(out, "B") == {n for u, n, s in fs(b, G40).ls()}, out)
    out = m.run_command("STAT B:DSK:")
    check("STAT B:DSK: 152 KB, 64 entries (A1.1 DPB)",
          kbytes(out) == 152 and re.search(r"64: 32\s+Byte Directory", out), out)
    out = m.run_command("STAT A:DSK:")
    check("A: keeps its 80DS DPB (632 KB)", kbytes(out) == 632, out)

    data = pattern(7, 60 * 256)
    m.poke(0x0100, data)
    n0 = len(m.fdc.log)
    m.run_command("SAVE 60 B:T.DAT")
    m.run_command("PIP B:P.COM=A:PIP.COM")
    w = writes(m, n0)
    check("writes to B: went to side 0, cylinders < 40 only",
          w and all(e[4] == 0 and e[3] < 40 for e in w if e[2] == 1),
          {(e[3], e[4]) for e in w})
    m.save_disks()
    fb = fs(b, G40)
    check("cpmfs (cpm40) reads T.DAT back byte-identical", fb.get("T.DAT")[:len(data)] == data)
    check("PIP to the 40-track disk: P.COM == PIP.COM",
          fb.get("P.COM") == fs(a, G80).get("PIP.COM"))
    m.run_command("PIP A:T.DAT=B:T.DAT")
    m.save_disks()
    check("PIP 40-track B: -> 80DS A: byte-identical",
          fs(a, G80).get("T.DAT")[:len(data)] == data)
    m.run_command("ERA A:T.DAT")

    # a disk change: 80DS in B:, ^C, then the 40-track disk again
    b80 = dsk.Disk.load(DISK)
    m.disks[1] = b80
    m.type("\x03")
    m.run_until()
    out = m.run_command("STAT B:DSK:")
    check("80DS disk put in B:, ^C: STAT B: 632 KB", kbytes(out) == 632, out)
    out = m.run_command("DIR B:")
    check("... and DIR B: lists it", "MOVCPM.COM" in dir_names(out, "B") and "T.DAT" not in dir_names(out, "B"), out)
    m.disks[1] = dsk.Disk.load(b)
    m.type("\x03")
    m.run_until()
    out = m.run_command("DIR B:")
    check("40-track disk back in B:, ^C: DIR B: lists it", "T.DAT" in dir_names(out, "B"), out)

    # empty drive: one Select error, back to the prompt; then insert
    out = m.run_command("DIR C:")
    out += m.run_until() if not out.rstrip().endswith(">") else ""
    if "Select" in out and not out.rstrip().endswith("A>"):
        out += answer(m, [" "])
    check("DIR C: with no disk: Bdos Err On C: Select, once, back to A>",
          out.count("Bdos Err On C: Select") == 1 and out.rstrip().endswith("A>"), out)
    m.disks[2] = dsk.Disk.load(A11_DISK)
    m.type("\x03")
    m.run_until()
    out = m.run_command("DIR C:")
    check("disk inserted in C:, ^C: DIR C: lists it", "PIP" in out, out)
    no_unknown(m)


def test_detection_quirks(tmp, a):
    b = copy(A11_DISK, tmp, "bq.dsk")

    # An FD1770 that ignores the verify flag of seeks (as the Spectrum
    # Next core does): detection uses Read Address, so nothing changes.
    m = fdd3000emu.Machine({0: a, 1: b}, labels=LABELS)
    orig = m.fdc.command

    def no_verify(c, orig=orig):
        return orig(c & ~0x04 if c < 0x80 else c)
    m.fdc.command = no_verify
    m.boot()
    m.run_until()
    out = m.run_command("STAT B:DSK:")
    check("seek-verify that never fails: 40-track B: still 152 KB", kbytes(out) == 152, out)
    out = m.run_command("STAT A:DSK:")
    check("... and the 80DS A: still 632 KB", kbytes(out) == 632, out)

    # A single-sided drive in B: ignores SIDE1#: side 1 reads side 0, H = 0
    m = fdd3000emu.Machine({0: a, 1: b}, labels=LABELS)
    side = m.side
    m.side = lambda: 0 if m.selected_drive() == 1 else side()
    m.boot()
    m.run_until()
    out = m.run_command("STAT B:DSK:")
    check("single-sided drive (side line ignored): 40-track B: is 152 KB",
          kbytes(out) == 152, out)
    no_unknown(m)


def test_format_sysgen_boot40(tmp, a):
    # an 80DS-formatted disk, reformatted to 40 tracks
    b = os.path.join(tmp, "f40.dsk")
    dsk.new_formatted(80, 2).save(b)
    m, out = machine({0: a, 1: b})
    m.run_command("FORMAT")
    out = answer(m, ["B", "4", "\r", "Y"])
    check("FORMAT B: 40 tracks completes", "Format completed" in out, out)
    check("FORMAT banner says Version 1.2", "Version 1.2" in m.output)
    answer(m, ["N"])
    m.save_disks()
    bd = dsk.Disk.load(b)
    ok = all(len(bd.tracks.get((c, 0), [])) == 16 and
             all(x.C == c and x.H == 0 for x in bd.tracks[(c, 0)]) for c in range(40))
    check("FORMAT wrote 40 cylinders x 16 sectors on side 0, C = cylinder, H = 0", ok)
    check("FORMAT left no IDs on cylinder 0 side 1 (old 80DS ones gone)",
          not bd.tracks.get((0, 1)))
    out = m.run_command("STAT B:DSK:")
    check("the new 40-track disk logs in as A1.1 (152 KB)", kbytes(out) == 152, out)

    m.run_command("SYSGEN")
    out = answer(m, ["A", "\r", "B", "\r"])
    check("SYSGEN A: -> 40-track B:", "FUNCTION COMPLETE" in out, out)
    answer(m, ["\r"])
    m.run_command("PIP B:=A:*.COM")
    m.save_disks()
    fb = fs(b, G40)
    check("SYSGEN put the A1.3 system on cylinders 0-1, side 0 (all 32 sectors)",
          fb.read_system() == SYSTEM)
    check("PIP B:=A:*.COM onto the 40-track disk", "STAT.COM" in {n for u, n, s in fb.ls()})

    # boot the 40-track A1.3 disk
    m2, out = machine({0: b})
    check("the 40-track A1.3 disk boots, whole sign-on", SIGNON in out and "TMX PORTUGAL" in out
          and out.rstrip().endswith("A>"), out)
    ipl = [(e[3], e[4], e[6]) for e in m2.fdc.log if e[1] == 0x80][:31]
    want = [(0, 0, r) for r in range(1, 16)] + [(1, 0, r) for r in range(16)]
    check("IPL: side 1 has no IDs, so it stepped to cylinder 1 side 0", ipl == want, ipl)
    out = m2.run_command("STAT DSK:")
    check("STAT A:DSK: 152 KB", kbytes(out) == 152, out)
    m2.poke(0xE000, b"\x76" * 0x800)
    n0 = len(m2.fdc.log)
    m2.type("\x03")
    out = m2.run_until()
    wb = [(e[3], e[4], e[6]) for e in m2.fdc.log[n0:] if e[1] == 0x80][:16]
    check("warm boot on the 40-track A: reads cylinder 0 sectors 1-15, cylinder 1 sector 0",
          wb == [(0, 0, r) for r in range(1, 16)] + [(1, 0, 0)], wb)
    check("warm boot restored the CCP", m2.peek(0xE000, 0x7A3) == SYSTEM[0x100:0x100 + 0x7A3])

    # swap A: to the 80DS disk and ^C: the warm boot follows the new disk
    m2.disks[0] = dsk.Disk.load(a)
    m2.poke(0xE000, b"\x76" * 0x800)
    n0 = len(m2.fdc.log)
    m2.type("\x03")
    out = m2.run_until()
    wb = [(e[3], e[4], e[6]) for e in m2.fdc.log[n0:] if e[1] == 0x80][:16]
    check("80DS disk swapped into A:, ^C: warm boot reads side 1 sector 0",
          wb == [(0, 0, r) for r in range(1, 16)] + [(0, 1, 0)], wb)
    out = m2.run_command("STAT DSK:")
    check("... and A: is 632 KB now", kbytes(out) == 632 and out.rstrip().endswith("A>"), out)

    # CONFIGUR on the 40-track disk: track 1 is cylinder 1 side 0
    lab = fdd3000emu.load_labels(LABELS)
    secno = ((lab["SIOTAB"] & 0xFF00) - 0xE000) // 256 + 1
    track, sec = divmod(secno, 16)
    for disk_name, path, want in (("40-track", b, (track, 0, sec)),
                                  ("80DS", a, (track // 2, track % 2, sec))):
        m3, out = machine({0: path})
        m3.run_command("CONFIGUR")
        n0 = len(m3.fdc.log)
        answer(m3, ["S", "A", "\r", " ", "Y", "\r"])
        w = [(e[3], e[4], e[6]) for e in writes(m3, n0)]
        check("CONFIGUR on a %s disk: one WRITE SECTOR at cyl/side/R %s" % (disk_name, want),
              w == [want], w)
        answer(m3, ["E"])
        m3.save_disks()
        m4, out = machine({0: path})
        check("... and that disk still boots", out.rstrip().endswith("A>"), out)
    check("CONFIGUR banner says Version 1.5", "Version 1.5" in m3.output)

    # FORMAT 80 x 2 is A1.2's format
    c = os.path.join(tmp, "f80.dsk")
    dsk.new_unformatted(80, 2).save(c)
    m5, out = machine({0: a, 1: c})
    m5.run_command("FORMAT")
    out = answer(m5, ["B", "8", "\r", "Y"])
    check("FORMAT B: 80 tracks completes", "Format completed" in out, out)
    answer(m5, ["N"])
    m5.save_disks()
    cd = dsk.Disk.load(c)
    check("FORMAT wrote 80 x 2 x 16 sectors, H = side",
          all(len(cd.tracks.get((cy, s), [])) == 16 and all(x.C == cy and x.H == s for x in cd.tracks[(cy, s)])
              for cy in range(80) for s in range(2)))
    out = m5.run_command("STAT B:DSK:")
    check("it logs in as 80DS (632 KB)", kbytes(out) == 632, out)
    no_unknown(m, m2, m5)
    return b


def test_backup(tmp, a, b40):
    # two drives, 40-track source: 40 tracks, side 0
    dst = os.path.join(tmp, "bk40.dsk")
    dsk.new_formatted(40, 1).save(dst)
    m, out = machine({0: a, 1: b40, 2: dst})
    m.run_command("BACKUP")
    out = answer(m, ["B", "C", "\r"], 4_000_000_000)
    check("BACKUP B: -> C: (40-track) completes", "Backup completed" in out, out)
    check("BACKUP banner says Version 1.2", "Version 1.2" in m.output)
    answer(m, ["N"])
    m.save_disks()
    sd, dd = dsk.Disk.load(b40), dsk.Disk.load(dst)
    check("40-track BACKUP identical on all 40 cylinders",
          all(sd.find(c, 0, r).data == dd.find(c, 0, r).data for c in range(40) for r in range(16)))
    check("40-track BACKUP read and wrote side 0 only",
          all(e[4] == 0 for e in m.fdc.log if e[2] in (1, 2) and e[1] & 0xC0 == 0x80))

    # one drive, 40-track: 6-track batches, 7 swaps
    master, slave = dsk.Disk.load(b40), dsk.new_formatted(40, 1)
    m2, out = machine({0: a, 1: master})
    m2.run_command("BACKUP")
    out = answer(m2, ["B", "B", "\r"], 4_000_000_000)
    swaps = 0
    for _ in range(60):
        tail = out[-120:]
        if "Insert Slave" in tail:
            m2.disks[1] = slave
            swaps += 1
        elif "Insert Master" in tail:
            m2.disks[1] = master
        elif "Backup completed" in m2.output[-400:] and "Another" in tail:
            break
        out = answer(m2, ["\r"], 4_000_000_000)
    check("one-drive 40-track BACKUP: 7 slave swaps (40 tracks / 6)", swaps == 7, swaps)
    check("one-drive 40-track BACKUP identical",
          all(master.find(c, 0, r).data == slave.find(c, 0, r).data for c in range(40) for r in range(16)))

    # two drives, 80DS source: all 160 tracks
    dst = os.path.join(tmp, "bk80.dsk")
    dsk.new_formatted(80, 2).save(dst)
    m3, out = machine({0: a, 1: dst})
    m3.run_command("BACKUP")
    out = answer(m3, ["A", "B", "\r"], 4_000_000_000)
    check("BACKUP A: -> B: (80DS) completes", "Backup completed" in out, out)
    answer(m3, ["N"])
    m3.save_disks()
    ad, dd = dsk.Disk.load(a), dsk.Disk.load(dst)
    check("80DS BACKUP identical on all 80 x 2 tracks",
          all(ad.find(c, s, r).data == dd.find(c, s, r).data
              for c in range(80) for s in range(2) for r in range(16)))
    no_unknown(m, m2, m3)


def test_movcpm(tmp, a):
    m, out = machine({0: a})
    out = m.run_command("MOVCPM 64 *")
    check("MOVCPM 64 *", "CONSTRUCTING 64k" in out, out)
    m.run_command("SAVE 41 CPM64.COM")
    m.save_disks()
    img = fs(a, G80).get("CPM64.COM")[0x800:0x800 + 8192]
    diff = [i for i in range(8192) if img[i] != SYSTEM[i]]
    check("MOVCPM 64 image == A1.3 system tracks (all 8192 bytes)", not diff,
          "first diff at %s" % (hex(min(diff)) if diff else None))
    no_unknown(m)


def main():
    for p in (DISK, A11_DISK):
        if not os.path.exists(p):
            sys.exit("%s missing: run make first" % p)
    tmp = tempfile.mkdtemp(prefix="cpm80ds-a13-")
    try:
        a = test_boot_80(tmp)
        test_40_in_b(tmp, a)
        test_detection_quirks(tmp, a)
        b40 = test_format_sysgen_boot40(tmp, a)
        test_backup(tmp, a, b40)
        test_movcpm(tmp, a)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    ok = all(results)
    print("%s: %d/%d checks" % ("ALL PASS" if ok else "FAILURES", sum(results), len(results)))
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
