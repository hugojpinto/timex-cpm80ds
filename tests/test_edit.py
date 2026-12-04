#!/usr/bin/env python3
"""Tests for EDIT.COM (src/edit.asm) on the FDD3000 emulator running the
A1.3 system, with a model of the Terminal 3000 screen (VT52 codes, as its
ROM handles them).

After every step the test rebuilds the text from the editor's gap buffer
and checks that the terminal shows exactly what it should: the lines from
the top line on (tabs expanded, the horizontal offset applied), the cursor
on its character and the right line and column on the status line.
Run `make` first (build/EDIT.COM, build/edit.lbl, build/a13).

    python3 tests/test_edit.py
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, ".."))
sys.path.insert(0, os.path.join(ROOT, "tools"))
import cpmfs        # noqa: E402
import dsk          # noqa: E402
import fdd3000emu   # noqa: E402

FAILS = []
EDIT = open(os.path.join(ROOT, "build", "EDIT.COM"), "rb").read()
SYM = fdd3000emu.load_labels(os.path.join(ROOT, "build", "edit.lbl"))
A13 = os.path.join(ROOT, "build", "a13")
SYSTEM = open(os.path.join(A13, "system.bin"), "rb").read()
G = cpmfs.PRESETS["cpm80ds"]
ESC = '\x1b'


def check(cond, what):
    print(('  ok   ' if cond else '  FAIL ') + what)
    if not cond:
        FAILS.append(what)


class Term:
    """The Terminal 3000 screen: rows x cols cells with an inverse bit."""

    def __init__(self, rows=24, cols=64):
        self.rows, self.cols = rows, cols
        self.ch = [[' '] * cols for _ in range(rows)]
        self.inv = [[0] * cols for _ in range(rows)]
        self.r = self.c = 0
        self.mode = None
        self.inverse = 0
        self.lastcol = 0                # characters written in the last column
        self.scrolls = 0                # scrolls up (LF on the bottom row)
        self.rscrolls = 0               # scrolls down (ESC I on the top row)

    def scroll_up(self):
        self.ch = self.ch[1:] + [[' '] * self.cols]
        self.inv = self.inv[1:] + [[self.inverse] * self.cols]

    def scroll_down(self):
        self.ch = [[' '] * self.cols] + self.ch[:-1]
        self.inv = [[self.inverse] * self.cols] + self.inv[:-1]

    def lf(self):
        if self.r == self.rows - 1:
            self.scroll_up()
            self.scrolls += 1
        else:
            self.r += 1

    def clear(self, r, c0):
        for c in range(c0, self.cols):
            self.ch[r][c] = ' '
            self.inv[r][c] = self.inverse

    def feed(self, data):
        for b in data:
            ch = chr(b)
            if self.mode == 'esc':
                self.mode = None
                if ch == 'A':
                    self.r = max(0, self.r - 1)
                elif ch == 'B':
                    self.r = min(self.rows - 1, self.r + 1)
                elif ch == 'C':
                    self.c = min(self.cols - 1, self.c + 1)
                elif ch == 'D':
                    self.c = max(0, self.c - 1)
                elif ch == 'H':
                    self.r = self.c = 0
                elif ch == 'I':
                    if self.r == 0:
                        self.scroll_down()
                        self.rscrolls += 1
                    else:
                        self.r -= 1
                elif ch == 'J':
                    self.clear(self.r, self.c)
                    for r in range(self.r + 1, self.rows):
                        self.clear(r, 0)
                elif ch == 'K':
                    self.clear(self.r, self.c)
                elif ch == 'L':
                    self.inverse = 1
                elif ch == 'M':
                    self.inverse = 0
                elif ch == 'Y':
                    self.mode = 'y1'
                continue
            if self.mode == 'y1':
                self.yr = b - 32
                self.mode = 'y2'
                continue
            if self.mode == 'y2':
                self.mode = None
                if 0 <= self.yr < self.rows and 0 <= b - 32 < self.cols:
                    self.r, self.c = self.yr, b - 32
                continue
            if ch == ESC:
                self.mode = 'esc'
            elif ch == '\r':
                self.c = 0
            elif ch == '\n':
                self.lf()
            elif ch == '\b':
                self.c = max(0, self.c - 1)
            elif ch == '\t':
                self.c = min(self.cols - 1, (self.c // 8 + 1) * 8)
            elif 32 <= b < 127:
                if self.c == self.cols - 1:
                    self.lastcol += 1
                self.ch[self.r][self.c] = ch
                self.inv[self.r][self.c] = self.inverse
                self.c += 1
                if self.c == self.cols:     # the terminal wraps at once
                    self.c = 0
                    self.lf()

    def row(self, r):
        return ''.join(self.ch[r])

    def text(self):
        return '\n'.join(self.row(r).rstrip() for r in range(self.rows))


def word(m, name):
    a = SYM[name]
    return m.m[a] | m.m[a + 1] << 8


def editor_state(m):
    """(text, cursor, top, hoff, line) from the editor's memory."""
    buf, gs, ge, tend = SYM['BUF'], word(m, 'GS'), word(m, 'GE'), word(m, 'TEND')
    text = bytes(m.m[buf:gs]) + bytes(m.m[ge:tend])
    return text.decode('latin-1'), gs - buf, word(m, 'TOPL'), word(m, 'HOFF'), word(m, 'LINE')


def expand(line):
    out = ''
    for ch in line:
        if ch == '\t':
            out += ' ' * (8 - len(out) % 8)
        elif ' ' <= ch < '\x7f':
            out += ch
        else:
            out += '?'
    return out


def verify(m, t, what):
    """The screen against the editor's text. Returns a list of problems."""
    text, cur, top, hoff, line = editor_state(m)
    w = t.cols - 1
    bad = []
    if top > cur or (top and text[top - 1] != '\n'):
        bad.append('top %d is not a line start at or before the cursor %d' % (top, cur))
    lines = text[top:].split('\n')
    for r in range(1, t.rows):
        want = expand(lines[r - 1])[hoff:hoff + w] if r - 1 < len(lines) else ''
        got = t.row(r)[:w].rstrip()
        if got != want.rstrip():
            bad.append('row %d: %r, want %r' % (r, got, want))
    # the cursor
    ls = text.rfind('\n', 0, cur) + 1
    col = len(expand(text[ls:cur]))
    row = 1 + text.count('\n', top, cur)
    if (t.r, t.c) != (row, col - hoff):
        bad.append('cursor at %s, want %s' % ((t.r, t.c), (row, col - hoff)))
    if line != text.count('\n', 0, cur) + 1:
        bad.append('LINE %d, want %d' % (line, text.count('\n', 0, cur) + 1))
    st = t.row(0)
    if ('Line %d ' % line) not in st or ('Col %d ' % (col + 1)) not in st + ' ':
        bad.append('status %r (line %d col %d)' % (st, line, col + 1))
    if t.inv[0][1] != 1 or t.inv[1][0] != 0:
        bad.append('inverse status line only')
    if t.lastcol:
        bad.append('%d characters in the last column' % t.lastcol)
    if bad:
        print('    ' + what + ':\n      ' + '\n      '.join(bad[:6]))
        print('    screen:\n' + '\n'.join('      |' + t.row(r) for r in range(t.rows)))
    return bad


class Session:
    """Steps of keys; after each, the screen is verified (and an optional
    check run). The first steps are typed at the CCP prompt."""

    def __init__(self, t, steps):
        self.t = t
        self.steps = list(steps)
        self.mark = 0
        self.last = None
        self.sent = []                  # bytes sent to the terminal per step
        self.problems = []

    def __call__(self, m):
        new = bytes(m.out[self.mark:])
        self.mark = len(m.out)
        self.t.feed(new)
        n = len(new)
        while True:
            if self.last is not None:
                keys, what, fn, ver = self.last
                self.sent.append((what, n))
                if ver:
                    p = verify(m, self.t, what)
                    self.problems += [what + ': ' + x for x in p]
                if fn:
                    fn(m, self.t, n)
                self.last = None
            if not self.steps:
                return
            st = self.steps.pop(0)
            keys, what = st[0], st[1]
            fn = st[2] if len(st) > 2 else None
            ver = st[3] if len(st) > 3 else True
            self.last = (keys, what, fn, ver)
            n = 0
            if keys:                    # an empty step is checked at once
                m.input += keys.encode('latin-1')
                return


class Disk:
    """An 80DS disk image with the A1.3 system and some files."""

    def __init__(self, files):
        self.d = dsk.new_formatted(80, 2)
        fs = cpmfs.CPMFS(self.d, G)
        fs.write_system(SYSTEM)
        for n, data in dict({'EDIT.COM': EDIT}, **files).items():
            fs.put(n, data)

    def get(self, name):
        try:
            return cpmfs.CPMFS(self.d, G).get(name)
        except FileNotFoundError:
            return None


class _Keys:
    def __init__(self, e):
        self.e = e

    def __iadd__(self, data):
        self.e.input.extend(data.decode('latin-1'))     # (type() would make
        self.e.waiting = False                          # ^J a CR)
        return self


class Machine:
    """fdd3000emu.Machine as the Session wants it: m (memory), out (bytes
    sent to the terminal), input (+= keys), icount (T-states), and
    on_prompt called whenever the CP/M program waits for a key."""

    def __init__(self, disk, limit):
        self.e = fdd3000emu.Machine({0: disk.d, 1: dsk.new_formatted(80, 2)},
                                    labels=os.path.join(A13, "cbios.lbl"))
        self.limit = limit
        self.on_prompt = None

    @property
    def m(self):
        return self.e.mem

    @property
    def out(self):
        return self.e.output.encode('latin-1')

    @property
    def input(self):
        return _Keys(self.e)

    @input.setter
    def input(self, v):
        pass

    @property
    def icount(self):
        return self.e.t

    def run(self):
        self.e.boot()
        start = self.e.t
        while True:
            self.e.run_until(max_ticks=max(1, self.limit - (self.e.t - start)))
            self.on_prompt(self)
            if not self.e.input:
                return


def disk_with(files):
    return Disk(files)


def run(disk, steps, cols=64, limit=4_000_000_000):
    t = Term(24, cols)
    s = Session(t, steps)
    m = Machine(disk, limit)
    m.on_prompt = s
    try:
        m.run()
    except (RuntimeError, TimeoutError) as e:
        print('  (stopped: %s)' % str(e)[:200])
    return m, t, s


def ccp(cmd, what='command'):
    return (cmd + '\r', what, None, False)


def file_of(disk, name):
    data = disk.get(name)
    if data is None:
        return None
    return data.split(b'\x1a')[0]


def ok_session(s, what):
    check(not s.problems, what + ': the screen always matched the text' +
          ('' if not s.problems else ' (%d problems)' % len(s.problems)))


# =============================================================================
def test_new_file():
    print('\n== A new file: type, save and exit')
    d = disk_with({})
    m, t, s = run(d, [
        ccp('EDIT NEW.TXT'),
        ('', 'start', lambda m, t, n: check('New file' in t.row(0) and 'A:NEW.TXT' in t.row(0),
                                             'status line: A:NEW.TXT, New file')),
        ('Hello world\rSecond line\r\tTabbed', 'typing'),
        ('\x0b', '^K', lambda m, t, n: check('^K' in t.row(0), '^K shown on the status line')),
        ('X', '^KX', None, False),
        ('', 'back at the prompt', lambda m, t, n: check(t.row(t.r).startswith('A>'), 'back at A>'), False)])
    ok_session(s, 'new file')
    check(file_of(d, 'NEW.TXT') == b'Hello world\r\nSecond line\r\n\tTabbed', 'NEW.TXT holds the text with CR LF')
    data = d.get('NEW.TXT')
    check(len(data) == 128 and data[34:] == b'\x1a' * 94, 'one record, ^Z to its end')
    check(file_of(d, 'NEW.BAK') is None, 'no NEW.BAK (there was no old file)')


def lines100():
    return ''.join('Line %d of the test file, some words here\r\n' % i for i in range(1, 101)).encode()


def test_moves_and_edits():
    print('\n== An existing file: moving, scrolling, editing, find, save')
    orig = lines100()
    d = disk_with({'TEST.TXT': orig})

    def small(limit):
        def f(m, t, n):
            check(n < limit, '%d bytes sent (< %d)' % (n, limit))
        return f

    def scrolled_up(m, t, n):
        check(t.scrolls >= 1 and n < 300, 'moving below the last row scrolls the terminal (LF), %d bytes' % n)

    def scrolled_down(m, t, n):
        check(t.rscrolls >= 1 and n < 300, 'moving above the top row scrolls back (ESC I), %d bytes' % n)

    def line_is(k):
        def f(m, t, n):
            check(word(m, 'LINE') == k, 'cursor on line %d (%d)' % (k, word(m, 'LINE')))
        return f

    m, t, s = run(d, [
        ccp('EDIT TEST.TXT'),
        ('', 'start', lambda m, t, n: check(t.row(1).startswith('Line 1 of') and t.row(23).startswith('Line 23 of'),
                                             'rows 1-23 show lines 1-23')),
        ('\x04', '^D', small(20)),
        ('\x18' * 22, '^X to the last row'),
        ('\x18', '^X past the bottom', scrolled_up),
        ('\x05' * 22, '^E to the top row'),
        ('\x05', '^E past the top', scrolled_down),
        ('\x03', '^C page down', line_is(23)),
        ('\x03\x03', '^C ^C'),
        ('\x12', '^R page up'),
        ('\x11C', '^QC end of file', line_is(101)),
        ('\x11R', '^QR start of file', line_is(1)),
        ('\x11Fline 57\r', '^QF find', line_is(57)),
        ('\x0c', '^L find again', line_is(57)),
        ('\x11F', '^QF prompt', lambda m, t, n: check('Find: ' in t.row(0) and (t.r, t.c) == (0, 44),
                                                        'Find: prompt, the cursor after it'), False),
        ('nowhere\r', 'not found', lambda m, t, n: check('Not found' in t.row(0), 'Not found')),
        ('\x11S', '^QS'),
        ('NEW ', 'insert'),
        ('\x19', '^Y delete line'),
        ('\x1bB', 'arrow down (ESC B)', line_is(58)),
        ('\x1bA', 'arrow up (ESC A)', line_is(57)),
        ('\x1bC\x1bC\x1bD', 'arrow right, right, left'),
        ('\x06\x06', '^F ^F word right'),
        ('\x01', '^A word left'),
        ('\x14', '^T delete word'),
        ('\x11Y', '^QY delete to end of line'),
        ('end', 'type'),
        ('\x0e', '^N split'),
        ('\x7f\x7f', 'DEL DEL'),
        ('\x07', '^G'),
        ('\x0bD', '^KD save and exit', None, False),
        ('', 'prompt', None, False)])
    ok_session(s, 'moves and edits')
    want = orig.decode().split('\r\n')
    # line 57 deleted by ^Y; then on line 58: right 1, ^F ^F (to "of"),
    # ^A (to "58"), ^T ("58 " goes), ^QY ("Line "), "end", ^N (a line
    # break, the cursor stays), DEL DEL ("Line e"), ^G (the break goes)
    del want[56]
    want[56] = 'Line e'
    got = file_of(d, 'TEST.TXT')
    check(got is not None and got.decode() == '\r\n'.join(want),
          'TEST.TXT: line 57 deleted, line 58 edited')
    if got is not None and got.decode() != '\r\n'.join(want):
        print('    got lines 55-58: %r' % got.decode().split('\r\n')[54:58])
    check(file_of(d, 'TEST.BAK') == orig.rstrip(b'\x1a'), 'TEST.BAK is the old file')
    check(file_of(d, 'TEST.$$$') is None, 'no TEST.$$$ left')


def test_long_lines():
    print('\n== Long lines, tabs and the horizontal offset; 80 columns')
    d = disk_with({'L.TXT': b'short\r\n' + b'x' * 150 + b'\r\n\tA\tB\r\n'})
    m, t, s = run(d, [
        ccp('EDIT L.TXT'),
        ('', 'start'),
        ('\x18\x11D', 'end of the 150 column line',
         lambda m, t, n: check(word(m, 'HOFF') > 0, 'the screen shows columns from %d' % word(m, 'HOFF'))),
        ('\x18', 'down to the tab line'),
        ('\x11D', 'end of the tab line'),
        ('\x05\x05', 'up twice: back to column 0', lambda m, t, n: check(word(m, 'HOFF') == 0, 'offset back to 0')),
        ('\x0bQ', 'quit (no changes)', None, False),
        ('', 'prompt', None, False)])
    ok_session(s, '64 columns')

    d = disk_with({'L.TXT': b'y' * 79 + b'z' * 30 + b'\r\nnext\r\n'})
    m, t, s = run(d, [
        ccp('EDIT L.TXT /80'),
        ('', 'start', lambda m, t, n: check(t.row(1) == 'y' * 79 + ' ', '79 columns used of 80')),
        ('\x11D', 'line end'),
        ('\x11S\x18', 'next line'),
        ('\x0bQ', 'quit', None, False),
        ('', 'prompt', None, False)], cols=80)
    ok_session(s, '80 columns')


def test_quit_and_fast():
    print('\n== Quit with changes; many keys at once')
    orig = lines100()
    d = disk_with({'Q.TXT': orig})
    keys = ('\x03' * 3 + 'abc\r' * 30 + '\x12' * 2 + '\x18' * 10 + 'xyz' + '\x7f' * 5)
    m, t, s = run(d, [
        ccp('EDIT Q.TXT'),
        ('', 'start'),
        (keys, 'a burst of %d keys' % len(keys)),
        ('\x0bQ', '^KQ', lambda m, t, n: check('Abandon changes (Y/N)?' in t.row(0), 'asks to abandon changes'), False),
        ('N', 'N: back to editing'),
        ('\x0bQ', '^KQ again', None, False),
        ('Y', 'Y', None, False),
        ('', 'prompt', lambda m, t, n: check(t.row(t.r).startswith('A>'), 'back at A>'), False)])
    ok_session(s, 'burst')
    check(file_of(d, 'Q.TXT') == orig and file_of(d, 'Q.BAK') is None, 'Q.TXT unchanged, no Q.BAK')


def test_join_at_top():
    print('\n== DEL at the start of the top row joins it to the line above')
    d = disk_with({'J.TXT': lines100()})

    def on_top(m, t, n):
        check(t.row(1).startswith('Line 23 of') and t.r == 1, 'page down: line 23 on the top row, the cursor on it')

    def joined(m, t, n):
        check(t.row(1).startswith('Line 22 of the test file, some words hereLine 23'),
              'the top row shows the joined line')

    m, t, s = run(d, [
        ccp('EDIT J.TXT'),
        ('', 'start'),
        ('\x03', 'page down', on_top),
        ('\x7f', 'DEL at the start of the top row', joined),
        ('\x7f' * 3, 'more DEL'),
        ('\x0bX', 'save', None, False), ('', 'prompt', None, False)])
    ok_session(s, 'join')
    got = file_of(d, 'J.TXT').decode().split('\r\n')
    check(len(got) == 100 and got[21] == 'Line 22 of the test file, some words hLine 23 of the test file, some words here',
          'lines 22 and 23 joined, 3 characters deleted')


def test_big_and_full():
    print('\n== A file too big for memory; a full disk')
    d = disk_with({'BIG.TXT': b'0123456789abcde\r\n' * 3500})       # 59.5 KB
    m, t, s = run(d, [ccp('EDIT BIG.TXT'), ('', 'prompt', None, False)])
    check('File too big for memory' in t.text(), 'File too big for memory')

    text = b'abcdefghijklmnopqrstuvwxyz0123456789\r\n' * 1300            # 49 KB
    d = disk_with({'T.TXT': text[:100] + b'\r\n'})
    # fill the disk: 628 KB of 4 KB blocks, leave 12 KB free
    d2 = disk_with({'T.TXT': text[:100] + b'\r\n'})
    used = 8 + 4                                    # EDIT.COM, T.TXT
    d2 = disk_with({'T.TXT': text[:100] + b'\r\n', 'FILL.DAT': bytes((628 - used - 12) * 1024)})
    paste = text.decode()[:20000].replace('\r\n', '\r')
    m, t, s = run(d2, [
        ccp('EDIT T.TXT'),
        ('', 'start'),
        (paste, 'type 20 KB', None, False),
        ('\x0bS', '^KS', lambda m, t, n: check('Disk full: not saved' in t.row(0), 'Disk full: not saved'), False),
        ('\x0bQ', 'quit', None, False), ('Y', 'Y', None, False), ('', 'prompt', None, False)],
        limit=15_000_000_000)
    check(file_of(d2, 'T.TXT') == text[:100] + b'\r\n' and file_of(d2, 'T.$$$') is None,
          'T.TXT unchanged, no T.$$$ left')


def test_help():
    print('\n== ^J help, then the screen comes back')
    d = disk_with({'H.TXT': lines100()})
    m, t, s = run(d, [
        ccp('EDIT H.TXT'),
        ('', 'start'),
        ('\x0a', 'help', lambda m, t, n: check('^KX save and exit' in t.text(), 'the help screen'), False),
        (' ', 'a key: the text again'),
        ('\x0bQ', 'quit', None, False), ('', 'prompt', None, False)])
    ok_session(s, 'help')


def test_random(seed=1986, steps=400):
    print('\n== %d steps of random keys (seed %d)' % (steps, seed))
    import random
    rnd = random.Random(seed)
    keys = (['\x05', '\x18', '\x13', '\x04', '\x01', '\x06', '\x12', '\x03', '\x07', '\x7f',
             '\x19', '\x14', '\x0e', '\r', '\t', '\x1bA', '\x1bB', '\x1bC', '\x1bD',
             '\x11S', '\x11D', '\x11R', '\x11C', '\x11Y'] + list('abc xyz') * 2 + ['x' * 70])
    text = b''.join(b'%d\t' % i + b'w ' * rnd.randint(0, 40) + b'\r\n' for i in range(300))
    d = disk_with({'R.TXT': text})
    work = []
    last = [0]

    def cost(m, t, n):
        work.append(m.icount - last[0])
        last[0] = m.icount

    st = [ccp('EDIT R.TXT'), ('', 'start', cost)]
    for i in range(steps):
        k = ''.join(rnd.choice(keys) for _ in range(rnd.choice((1, 1, 1, 2, 3, 6))))
        st.append((k, 'step %d %r' % (i, k), cost))
    st += [('\x0bX', 'save', None, False), ('', 'prompt', None, False)]
    m, t, s = run(d, st, limit=20_000_000_000)
    ok_session(s, 'random keys')
    check(file_of(d, 'R.TXT') is not None and file_of(d, 'R.BAK') == text, 'saved; R.BAK is the old file')
    work.sort()
    print('    T-states per step: median %d, 90%% %d, max %d' % (
        work[len(work) // 2], work[len(work) * 9 // 10], work[-1]))


def main():
    print('EDIT.COM: %d bytes, text from %04Xh' % (len(EDIT), SYM['BUF']))
    test_new_file()
    test_moves_and_edits()
    test_long_lines()
    test_quit_and_fast()
    test_join_at_top()
    test_big_and_full()
    test_help()
    test_random()
    print('\n%s' % ('ALL PASSED' if not FAILS else '%d FAILED:\n  ' % len(FAILS) + '\n  '.join(FAILS)))
    sys.exit(1 if FAILS else 0)


if __name__ == '__main__':
    main()
