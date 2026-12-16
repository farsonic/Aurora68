#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
#
# termmodel.py - Aurora68 Terminal's own Pascal (a68term.pas) run on the host: the program is translated into
# Python, its screen, cursor and answers kept, the Lisa's drawing, windows and network left out.
#
# Backstory (16 December 2026). The escape sequences of libvterm and st went into the Terminal the same night as
# a test BBS (bbstest.py) to try it against. A build takes ten minutes or more on the Workshop and the Lisa's own
# units are not here, so nothing could be compiled; a model written separately in Python would only have tested
# what its writer believed the Pascal did. This translates the Pascal itself, the subset the program is written
# in: CONST and VAR, procedures and functions with value parameters, IF, WHILE, FOR, REPEAT, CASE, arrays with
# their bounds checked as {$R+} checks them (not under {$R-}), strings counted from 1, AND and OR with both sides
# worked out as Lisa Pascal does, DIV and MOD truncating. Every name the program takes from the Lisa's units
# (QuickDraw, the window manager, LisaTCP) does nothing here and gives 0, unless FAKES has it.
#
# Later the same day, for ZMODEM: procedures with VAR parameters of plain types (numbers, strings) are run too,
# the arguments copied in and out; a unit's procedure called as a statement may give its VAR arguments values
# (its fake returns them as a dict by position); @ of an array is an Addr the fakes can read and write through;
# set constants ([dwrite]) are lists. FAKES holds zcrc.asm's two CRCs (as the 68000 gives them, signed) and
# whatever a test adds: Lisa OS's file calls (bbstest.py's FakeDisk), the clock.
#
#   from termmodel import TermModel
#   t = TermModel('a68term.pas'); answer = t.feed(b'\x1b[6n'); t.text(); t.cursor()

import re
import sys

KEYWORDS = {'program', 'uses', 'const', 'type', 'var', 'procedure', 'function', 'begin', 'end', 'if', 'then',
            'else', 'while', 'do', 'for', 'to', 'downto', 'repeat', 'until', 'case', 'of', 'otherwise', 'and', 'or',
            'not', 'div', 'mod', 'nil', 'true', 'false', 'forward', 'external', 'packed', 'array', 'record', 'string',
            'in', 'with', 'goto'}


class PasError(Exception):
    pass


class RangeError(Exception):
    pass


class Blob:
    """a value of a type from the Lisa's units: any field or element, nothing in it"""

    def __getattr__(self, k):
        if k.startswith('__'):
            raise AttributeError(k)
        v = Blob()
        object.__setattr__(self, k, v)
        return v

    def __getitem__(self, k):
        return 0

    def __setitem__(self, k, v):
        pass


class PStr:
    """a Lisa Pascal string: counted from 1, s[0] its length, a capacity"""

    def __init__(self, s='', cap=255):
        self.c = list(str(s))
        self.cap = cap

    def __getitem__(self, i):
        if i == 0:
            return chr(len(self.c))
        if i < 1 or i > self.cap:
            if G.rcheck > 0:
                raise RangeError('string index %d' % i)
            return '\0'
        return self.c[i - 1] if i <= len(self.c) else '\0'

    def __setitem__(self, i, v):
        if i == 0:
            n = ord(v)
            self.c = (self.c + ['\0'] * n)[:n]
        else:
            while len(self.c) < i:
                self.c.append('\0')
            self.c[i - 1] = v

    def __str__(self):
        return ''.join(self.c)

    def __len__(self):
        return len(self.c)

    def __eq__(self, o):
        return str(self) == str(o)

    def __ne__(self, o):
        return str(self) != str(o)

    def __hash__(self):
        return hash(str(self))


class PArr:
    """an array with its bounds, checked unless under {$R-}"""

    def __init__(self, lo, hi, make):
        self.lo, self.hi = lo, hi
        self.v = [make() for _ in range(hi - lo + 1)]
        self.blank = make()

    def __getitem__(self, i):
        if i < self.lo or i > self.hi:
            if G.rcheck > 0:
                raise RangeError('index %d outside %d..%d' % (i, self.lo, self.hi))
            return self.blank
        return self.v[i - self.lo]

    def __setitem__(self, i, x):
        if i < self.lo or i > self.hi:
            if G.rcheck > 0:
                raise RangeError('index %d outside %d..%d' % (i, self.lo, self.hi))
            return
        self.v[i - self.lo] = x


class Globals:
    rcheck = 1


G = Globals()


def pdiv(a, b):
    q = abs(a) // abs(b)
    return q if (a >= 0) == (b >= 0) else -q


def pmod(a, b):
    return a - b * pdiv(a, b)


def cp(x):
    if isinstance(x, PStr):
        return PStr(str(x), x.cap)
    return x


def b_concat(*a):
    return PStr(''.join(str(x) for x in a))


def b_copy(s, i, n):
    return PStr(str(s)[i - 1:i - 1 + n])


def b_ord(x):
    return ord(x) if isinstance(x, str) else int(x)


def b_length(s):
    return len(s)


def b_pos(sub, s):
    return str(s).find(str(sub)) + 1


class Box:
    """a VAR argument: copied in, and out after the call"""

    def __init__(self, v):
        self.v = v


class Addr:
    """@ of an array, or of one of its elements: what Lisa OS's calls read from and write to"""

    def __init__(self, arr, i):
        self.arr, self.i = arr, i

    def __add__(self, n):
        return Addr(self.arr, self.i + n)

    def read(self, n):
        out = bytearray()
        for k in range(n):
            v = self.arr[self.i + k]
            out.append(ord(v) if isinstance(v, str) else v & 255)
        return bytes(out)

    def write(self, data):
        for k, b in enumerate(data):
            self.arr[self.i + k] = chr(b)


def b_ord4(x):
    return x if isinstance(x, Addr) else int(x)


def signed(v, bits):
    v &= (1 << bits) - 1
    return v - (1 << bits) if v >> (bits - 1) else v


def zcrc16(crc, b):
    """zcrc.asm's ZCrc16, as the 68000 leaves it: an INTEGER"""
    c = (crc & 0xFFFF) ^ ((b & 255) << 8)
    for _ in range(8):
        c = ((c << 1) ^ 0x1021) & 0xFFFF if c & 0x8000 else (c << 1) & 0xFFFF
    return signed(c, 16)


def zcrc32(crc, b):
    """zcrc.asm's ZCrc32: a LONGINT"""
    c = (crc & 0xFFFFFFFF) ^ (b & 255)
    for _ in range(8):
        c = (c >> 1) ^ 0xEDB88320 if c & 1 else c >> 1
    return signed(c, 32)


FAKES = {'zcrc16': zcrc16, 'zcrc32': zcrc32}

BUILTINS = {'ord': 'b_ord', 'chr': 'chr', 'odd': '(lambda x: x % 2 != 0)', 'abs': 'abs', 'length': 'b_length',
            'concat': 'b_concat', 'copy': 'b_copy', 'ord4': 'b_ord4', 'pos': 'b_pos', 'trunc': 'int',
            'round': 'round'}


def tokens(text):
    out = []
    i = 0
    rcheck = True
    n = len(text)
    while i < n:
        c = text[i]
        if c.isspace():
            i += 1
        elif c == '{':
            j = text.index('}', i)
            body = text[i + 1:j].strip().upper()
            if body.startswith('$R-'):
                rcheck = False
            elif body.startswith('$R+'):
                rcheck = True
            i = j + 1
        elif text.startswith('(*', i):
            i = text.index('*)', i) + 2
        elif c == "'":
            j = i + 1
            s = ''
            while True:
                if text[j] == "'":
                    if j + 1 < n and text[j + 1] == "'":
                        s += "'"
                        j += 2
                        continue
                    break
                s += text[j]
                j += 1
            out.append(('str', s, rcheck))
            i = j + 1
        elif c.isdigit() or (c == '$' and i + 1 < n and text[i + 1] in '0123456789ABCDEFabcdef'):
            m = re.match(r'\$[0-9A-Fa-f]+|\d+', text[i:])
            t = m.group(0)
            out.append(('num', int(t[1:], 16) if t[0] == '$' else int(t), rcheck))
            i += len(t)
        elif c.isalpha() or c == '_':
            m = re.match(r'[A-Za-z_][A-Za-z0-9_]*', text[i:])
            w = m.group(0).lower()
            out.append(('kw' if w in KEYWORDS else 'id', w, rcheck))
            i += len(w)
        else:
            for sym in (':=', '<=', '>=', '<>', '..'):
                if text.startswith(sym, i):
                    out.append(('sym', sym, rcheck))
                    i += 2
                    break
            else:
                out.append(('sym', c, rcheck))
                i += 1
    out.append(('eof', None, rcheck))
    return out


class Translator:
    def __init__(self, text):
        self.t = tokens(text)
        self.p = 0
        self.consts = {}
        self.globals = {}          # name -> type description
        self.routines = {}         # name -> (params [(name, isvar)], isfunc)
        self.bodies = []           # (name, start, end, rcheck)
        self.py = []
        self.stubbed = []

    # ---- tokens ----
    def peek(self, k=0):
        return self.t[self.p + k]

    def next(self):
        tok = self.t[self.p]
        self.p += 1
        return tok

    def accept(self, v):
        if self.t[self.p][1] == v and self.t[self.p][0] in ('kw', 'sym'):
            self.p += 1
            return True
        return False

    def expect(self, v):
        if not self.accept(v):
            raise PasError('expected %r, found %r at token %d' % (v, self.t[self.p][1], self.p))

    # ---- declarations ----
    def const_value(self, toks):
        src = ' '.join(str(x[1]) for x in toks)
        for k in sorted(self.consts, key=len, reverse=True):
            src = re.sub(r'\b%s\b' % k, str(self.consts[k]), src)
        return eval(src.replace('div', '//'), {})

    def type_desc(self):
        """the type at the cursor as a description: ('int'), ('str', cap), ('arr', lo, hi, elem), ('blob')"""
        packed = self.accept('packed')
        tok = self.peek()
        if tok[1] == 'array':
            self.next()
            self.expect('[')
            lo = self.bound()
            self.expect('..')
            hi = self.bound()
            self.expect(']')
            self.expect('of')
            return ('arr', lo, hi, self.type_desc())
        if tok[1] == 'string':
            self.next()
            cap = 255
            if self.accept('['):
                cap = self.bound()
                self.expect(']')
            return ('str', cap)
        if tok[1] == 'record':
            depth = 1
            self.next()
            while depth:
                w = self.next()[1]
                if w in ('record', 'case'):
                    depth += 1 if w == 'record' else 0
                if w == 'end':
                    depth -= 1
            return ('blob',)
        if tok[0] == 'num' or (tok[0] == 'sym' and tok[1] == '-'):
            self.bound()
            self.expect('..')
            self.bound()
            return ('int',)
        if tok[1] == '^':
            self.next()
            self.next()
            return ('blob',)
        name = self.next()[1]
        if name in ('integer', 'longint', 'char', 'boolean'):
            return (name,)
        if name in self.types:
            return self.types[name]
        return ('blob',)

    def bound(self):
        toks = []
        while self.peek()[1] not in ('..', ']', ',', ';') or self.peek()[0] in ('id', 'num'):
            if self.peek()[1] in ('..', ']') and self.peek()[0] == 'sym':
                break
            toks.append(self.next())
        return self.const_value(toks)

    def declarations(self):
        self.types = {'linestr': ('str', 100)}
        while self.peek()[0] != 'eof':
            tok = self.peek()
            if tok[1] == 'const' and tok[0] == 'kw':
                self.next()
                while self.peek()[0] == 'id' and self.peek(1)[1] == '=':
                    name = self.next()[1]
                    self.next()
                    toks = []
                    while self.peek()[1] != ';':
                        toks.append(self.next())
                    self.next()
                    try:
                        self.consts[name] = self.const_value(toks)
                    except Exception:
                        self.consts[name] = 0
            elif tok[1] == 'type' and tok[0] == 'kw':
                self.next()
                while self.peek()[0] == 'id' and self.peek(1)[1] == '=':
                    name = self.next()[1]
                    self.next()
                    self.types[name] = self.type_desc()
                    self.expect(';')
            elif tok[1] == 'var' and tok[0] == 'kw':
                self.next()
                while self.peek()[0] == 'id':
                    names = [self.next()[1]]
                    while self.accept(','):
                        names.append(self.next()[1])
                    self.expect(':')
                    d = self.type_desc()
                    self.expect(';')
                    for nm in names:
                        self.globals[nm] = d
            elif tok[1] in ('procedure', 'function'):
                self.routine()
            elif tok[1] == 'begin':
                break
            else:
                self.next()

    def params(self):
        ps = []
        if self.accept('('):
            while not self.accept(')'):
                isvar = self.accept('var')
                names = [self.next()[1]]
                while self.accept(','):
                    names.append(self.next()[1])
                self.expect(':')
                d = self.type_desc()
                for nm in names:
                    ps.append((nm, isvar, d))
                self.accept(';')
        return ps

    def routine(self):
        isfunc = self.next()[1] == 'function'
        name = self.next()[1]
        ps = self.params()
        if isfunc and self.accept(':'):
            self.type_desc()
        self.expect(';')
        if self.peek()[1] in ('forward', 'external'):
            ext = self.next()[1] == 'external'
            self.expect(';')
            if name not in self.routines:
                self.routines[name] = (ps, isfunc, ext)
            return
        if name in self.routines and not ps:
            ps = self.routines[name][0]
        self.routines[name] = (ps, isfunc, False)
        locs = {}
        while self.peek()[1] in ('var', 'const', 'type'):
            kind = self.next()[1]
            while self.peek()[0] == 'id':
                names = [self.next()[1]]
                while self.accept(','):
                    names.append(self.next()[1])
                if kind == 'const':
                    self.expect('=')
                    toks = []
                    while self.peek()[1] != ';':
                        toks.append(self.next())
                    self.consts[names[0]] = self.const_value(toks)
                    self.expect(';')
                    continue
                self.expect(':')
                d = self.type_desc()
                self.expect(';')
                for nm in names:
                    locs[nm] = d
        start = self.p
        rcheck = self.peek()[2]
        self.skip_block()
        self.expect(';')
        self.bodies.append((name, ps, locs, start, isfunc, rcheck))

    def skip_block(self):
        self.expect('begin')
        depth = 1
        while depth:
            w = self.next()
            if w[0] == 'kw' and w[1] in ('begin', 'case', 'record'):
                depth += 1
            elif w[0] == 'kw' and w[1] == 'end':
                depth -= 1

    # ---- code ----
    def make(self, d):
        if d[0] in ('integer', 'longint', 'int'):
            return '0'
        if d[0] == 'boolean':
            return 'False'
        if d[0] == 'char':
            return "'\\0'"
        if d[0] == 'str':
            return 'PStr("", %d)' % d[1]
        if d[0] == 'arr':
            return 'PArr(%d, %d, lambda: %s)' % (d[1], d[2], self.make(d[3]))
        return 'Blob()'

    def translate(self):
        self.declarations()
        out = ['def _init():']
        for k, v in self.consts.items():
            out.append('    G.%s = %r' % (k, v))
        for k, d in self.globals.items():
            out.append('    G.%s = %s' % (k, self.make(d)))
        out.append('    pass')
        for name, ps, locs, start, isfunc, rcheck in self.bodies:
            if not self.runs(name):
                self.stubbed.append(name)
                continue
            self.cur = (name, {p for p, _, _ in ps} | set(locs), isfunc, {p for p, v, _ in ps if v})
            self.p = start
            try:
                body = self.compound(2)
            except PasError as e:
                raise PasError('%s: %s' % (name, e))
            out.append('def p_%s(%s):' % (name, ', '.join('l_' + p for p, _, _ in ps)))
            for p, isvar, _ in ps:
                if not isvar:
                    out.append('    l_%s = cp(l_%s)' % (p, p))
            for k, d in locs.items():
                out.append('    l_%s = %s' % (k, self.make(d)))
            out.append('    _res = 0')
            if not rcheck:
                out.append('    G.rcheck -= 1')
                out.append('    try:')
                out += ['    ' + x for x in body]
                out.append('    finally:')
                out.append('        G.rcheck += 1')
            else:
                out += body
            out.append('    return _res')
        return '\n'.join(out) + '\n'

    def runs(self, name):
        """a routine of the program's run here: its VAR parameters, if any, are numbers or strings"""
        ps, isfunc, ext = self.routines[name]
        return not ext and all(d[0] in ('integer', 'longint', 'int', 'boolean', 'char', 'str')
                               for _, v, d in ps if v)

    def compound(self, ind):
        self.expect('begin')
        lines = []
        while not self.accept('end'):
            lines += self.statement(ind)
            self.accept(';')
        return lines or [' ' * ind * 2 + 'pass']

    def block_of(self, ind):
        lines = self.statement(ind)
        return lines or [' ' * ind * 2 + 'pass']

    def statement(self, ind):
        sp = ' ' * ind * 2
        tok = self.peek()
        w = tok[1]
        if tok[0] == 'kw':
            if w == 'begin':
                return self.compound(ind)
            if w == 'if':
                self.next()
                cond = self.expr()
                self.expect('then')
                lines = [sp + 'if %s:' % cond] + self.block_of(ind + 1)
                if self.accept('else'):
                    lines += [sp + 'else:'] + self.block_of(ind + 1)
                return lines
            if w == 'while':
                self.next()
                cond = self.expr()
                self.expect('do')
                return [sp + 'while %s:' % cond] + self.block_of(ind + 1)
            if w == 'repeat':
                self.next()
                body = []
                while not self.accept('until'):
                    body += self.statement(ind + 1)
                    self.accept(';')
                cond = self.expr()
                return [sp + 'while True:'] + (body or [sp + '  pass']) + [sp + '  if %s: break' % cond]
            if w == 'for':
                self.next()
                var = self.name_ref(self.next()[1])
                self.expect(':=')
                a = self.expr()
                down = self.next()[1] == 'downto'
                b = self.expr()
                self.expect('do')
                body = self.block_of(ind + 1)
                rng = 'range(%s, (%s) - 1, -1)' % (a, b) if down else 'range(%s, (%s) + 1)' % (a, b)
                return [sp + 'for _v in %s:' % rng, sp + '  %s = _v' % var] + body
            if w == 'case':
                self.next()
                sel = self.expr()
                self.expect('of')
                lines = [sp + '_c = %s' % sel]
                first = True
                while True:
                    if self.accept('end'):
                        break
                    if self.accept('otherwise'):
                        body = []
                        while not self.accept('end'):
                            body += self.statement(ind + 1)
                            self.accept(';')
                        lines += [sp + ('else:' if not first else 'if True:')] + (body or [sp + '  pass'])
                        break
                    tests = []
                    while True:
                        lo = self.expr()
                        if self.accept('..'):
                            hi = self.expr()
                            tests.append('(%s <= _c <= %s)' % (lo, hi))
                        else:
                            tests.append('(_c == %s)' % lo)
                        if not self.accept(','):
                            break
                    self.expect(':')
                    body = self.block_of(ind + 1)
                    self.accept(';')
                    lines += [sp + ('if ' if first else 'elif ') + ' or '.join(tests) + ':'] + body
                    first = False
                return lines
            if w in ('end', 'else', 'until', 'otherwise'):
                return []
            raise PasError('statement %r' % w)
        if tok[0] == 'sym' and w == ';':
            return []
        if tok[0] != 'id':
            raise PasError('statement starts with %r' % (w,))
        name = self.next()[1]
        if name == self.cur[0] and self.cur[2] and self.accept(':='):
            return [sp + '_res = %s' % self.expr()]
        self.last_args = None
        target = self.designator(name)
        if self.accept(':='):
            return [sp + '%s = cp(%s)' % (target, self.expr())]
        args = self.last_args
        if name in self.routines and name not in self.cur[1] and args is not None and self.runs(name):
            ps = self.routines[name][0]
            if any(v for _, v, _ in ps):
                lines, call = [], []
                for k, a in enumerate(args):
                    if k < len(ps) and ps[k][1]:
                        lines.append(sp + '_b%d = Box(%s)' % (k, a))
                        call.append('_b%d' % k)
                    else:
                        call.append(a)
                lines.append(sp + 'p_%s(%s)' % (name, ', '.join(call)))
                for k, a in enumerate(args):
                    if k < len(ps) and ps[k][1] and LVALUE.match(a):
                        lines.append(sp + '%s = _b%d.v' % (a, k))
                return lines
        if target.startswith('stub(') and args:
            lines = [sp + '_o = ' + target, sp + 'if isinstance(_o, dict):']
            for k, a in enumerate(args):
                if LVALUE.match(a):
                    lines.append(sp + '  if %d in _o: %s = _o[%d]' % (k, a, k))
            return lines + [sp + '  pass']
        if name in self.routines or name in BUILTINS:
            return [sp + target if target.endswith(')') else sp + target + '()']
        return [sp + target if target.endswith(')') else sp + 'stub(%r)' % name]

    def name_ref(self, name):
        if name in self.cur[1]:
            return 'l_' + name + ('.v' if len(self.cur) > 3 and name in self.cur[3] else '')
        if name == self.cur[0] and self.cur[2]:
            return '_res'
        if name in self.globals or name in self.consts:
            return 'G.' + name
        return None

    def designator(self, name):
        """a name with its indexes and fields, or a call with its arguments"""
        if name in self.routines and name not in self.cur[1]:
            args = []
            if self.peek()[1] == '(' and self.peek()[0] == 'sym':
                self.next()
                if not self.accept(')'):
                    args.append(self.arg())
                    while self.accept(','):
                        args.append(self.arg())
                    self.expect(')')
            ps, isfunc, ext = self.routines[name]
            self.last_args = args
            if not self.runs(name) or (isfunc and any(v for _, v, _ in ps)):
                return 'stub(%r, %s)' % (name, ', '.join(args))
            return 'p_%s(%s)' % (name, ', '.join(args))
        if name in BUILTINS:
            args = []
            self.expect('(')
            args.append(self.expr())
            while self.accept(','):
                args.append(self.expr())
            self.expect(')')
            return '%s(%s)' % (BUILTINS[name], ', '.join(args))
        ref = self.name_ref(name)
        if ref is None:
            if self.peek()[1] == '(' and self.peek()[0] == 'sym':
                self.next()
                args = []
                if not self.accept(')'):
                    args.append(self.arg())
                    while self.accept(','):
                        args.append(self.arg())
                    self.expect(')')
                self.last_args = args
                return 'stub(%r, %s)' % (name, ', '.join(args))
            ref = 'stubv(%r)' % name
        while True:
            if self.accept('['):
                ref += '[%s]' % self.expr()
                while self.accept(','):
                    ref += '[%s]' % self.expr()
                self.expect(']')
            elif self.accept('.'):
                ref += '.' + self.next()[1]
            elif self.accept('^'):
                pass
            else:
                return ref

    def address(self):
        """@ and a name: an Addr for an array of the program's, else 0"""
        nm = self.next()[1]
        ref = self.name_ref(nm)
        if ref is None or nm in self.routines:
            if self.peek()[1] == '[':
                self.designator(nm)
            return '0'
        if self.accept('['):
            i = self.expr()
            self.expect(']')
            return 'Addr(%s, %s)' % (ref, i)
        return 'Addr(%s, %s.lo)' % (ref, ref)

    def arg(self):
        if self.accept('@'):
            return self.address()
        return self.expr()

    REL = {'=': '==', '<>': '!=', '<': '<', '>': '>', '<=': '<=', '>=': '>='}

    def expr(self):
        a = self.simple()
        tok = self.peek()
        if tok[0] == 'sym' and tok[1] in self.REL:
            self.next()
            b = self.simple()
            return '(%s %s %s)' % (a, self.REL[tok[1]], b)
        if tok[1] == 'in' and tok[0] == 'kw':
            raise PasError('IN')
        return a

    def simple(self):
        neg = ''
        if self.accept('-'):
            neg = '-'
        else:
            self.accept('+')
        a = self.term()
        if neg:
            a = '(-%s)' % a
        while True:
            tok = self.peek()
            if tok[0] == 'sym' and tok[1] in '+-' and tok[1]:
                self.next()
                a = '(%s %s %s)' % (a, tok[1], self.term())
            elif tok[0] == 'kw' and tok[1] == 'or':
                self.next()
                a = '(bool(%s) | bool(%s))' % (a, self.term())
            else:
                return a

    def term(self):
        a = self.factor()
        while True:
            tok = self.peek()
            if tok[0] == 'sym' and tok[1] == '*':
                self.next()
                a = '(%s * %s)' % (a, self.factor())
            elif tok[0] == 'kw' and tok[1] == 'div':
                self.next()
                a = 'pdiv(%s, %s)' % (a, self.factor())
            elif tok[0] == 'kw' and tok[1] == 'mod':
                self.next()
                a = 'pmod(%s, %s)' % (a, self.factor())
            elif tok[0] == 'kw' and tok[1] == 'and':
                self.next()
                a = '(bool(%s) & bool(%s))' % (a, self.factor())
            else:
                return a

    def factor(self):
        tok = self.next()
        k, w = tok[0], tok[1]
        if k == 'num':
            return str(w)
        if k == 'str':
            return repr(w) if len(w) == 1 else 'PStr(%r)' % w
        if k == 'kw':
            if w == 'not':
                return '(not %s)' % self.factor()
            if w == 'true':
                return 'True'
            if w == 'false':
                return 'False'
            if w == 'nil':
                return 'None'
            raise PasError('factor %r' % w)
        if k == 'sym' and w == '(':
            e = self.expr()
            self.expect(')')
            return e
        if k == 'sym' and w == '@':
            return self.address()
        if k == 'sym' and w == '[':
            items = []
            if not self.accept(']'):
                items.append(self.expr())
                while self.accept(','):
                    items.append(self.expr())
                self.expect(']')
            return '[%s]' % ', '.join(items)
        if k == 'id':
            return self.designator(w)
        raise PasError('factor %r' % (w,))


LVALUE = re.compile(r'^(G\.\w+|l_\w+)(\.\w+|\[[^\[\]]*\])*$')


def stub(name, *args):
    f = FAKES.get(name)
    if f is not None:
        return f(*args)
    return 0


def stubv(name):
    f = FAKES.get(name)
    if f is not None:
        return f()
    return 0


class TermModel:
    """the Terminal's screen after the bytes a far end sent, and what the Terminal answered"""

    def __init__(self, path):
        tr = Translator(open(path, encoding='latin-1').read())
        self.source = tr.translate()
        self.stubbed = tr.stubbed
        ns = {'G': G, 'PStr': PStr, 'PArr': PArr, 'Blob': Blob, 'pdiv': pdiv, 'pmod': pmod, 'cp': cp,
              'b_concat': b_concat, 'b_copy': b_copy, 'b_ord': b_ord, 'b_length': b_length, 'b_pos': b_pos,
              'stub': stub, 'stubv': stubv, 'Box': Box, 'Addr': Addr, 'b_ord4': b_ord4}
        exec(compile(self.source, path + ' (translated)', 'exec'), ns)
        self.ns = ns
        ns['_init']()
        ns['p_initialize']()
        G.mode = G.mdtel
        G.telsock = 1

    def call(self, name, *args):
        return self.ns['p_' + name.lower()](*args)

    def set(self, name, value):
        setattr(G, name.lower(), value)

    def get(self, name):
        return getattr(G, name.lower())

    def feed(self, data):
        """the bytes from the far end, as TelNow hands them on; the Terminal's answer"""
        for b in data:
            self.call('TelByte', b)
        out = bytes(ord(G.txbuf[i]) for i in range(G.txlen))
        G.txlen = 0
        return out

    def cursor(self):
        """row and column, from 1, as ESC [ 6 n would say (a full line's column is the last)"""
        return G.currow + 1, min(G.curcol, G.ncols - 1) + 1

    def cell(self, row, col):
        """row and column from 0: the character's code, its colours and attributes"""
        at = self.call('Place', row, col)
        return ord(G.scr[at]), ord(G.cellfg[at]), ord(G.cellbg[at]), ord(G.cellat[at])

    def text(self):
        rows = []
        for r in range(G.nrows):
            line = ''
            for c in range(G.ncols):
                n = self.cell(r, c)[0]
                line += chr(n) if 32 <= n < 127 else (bytes([n]).decode('cp437') if n >= 128 else '~')
            rows.append(line.rstrip())
        return rows


if __name__ == '__main__':
    m = TermModel(sys.argv[1] if len(sys.argv) > 1 else 'a68term.pas')
    print('translated; routines left out (VAR parameters of the units\' types):', ', '.join(m.stubbed))
    print(m.feed(b'\x1b[255;255H\x1b[6n'), m.cursor())
