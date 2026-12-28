#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
#
# pascheck.py - checks of a Lisa Pascal source for mistakes the Workshop's compiler, or the program running,
# finds only after a build of ten minutes or more.
#
# Backstory (16 December 2026). Three faults reached the owner's builds the same day. The LisaTCP unit declared
# two routines named LtV4 ("Identifier not of the appropriate class"); the Clock had a variable pickReg and a
# procedure PickReg, the same name to Lisa Pascal, which ignores case; and Aurora68 Terminal's command history
# tested (histN = 0) OR (histText[histN - 1] <> ...). Lisa Pascal works out both sides of AND and OR, so with no
# history it read entry -1, the range check ended the program, and the desktop said the tool was "having
# technical difficulties" after every command. None of the three can be compiled here (no Lisa units), so these
# checks read the source instead:
#
#   duplicate   a name declared twice at the outer level (routines, CONST, TYPE, VAR), a FORWARD or EXTERNAL
#               declaration and an interface's routines in their implementation excepted
#   shadow      a local or parameter with the name of an outer routine (legal, but the routine cannot then be
#               called inside); with --unit FILE the unit's interface counts as outer too
#   comments    a { inside a comment, a } outside one, and BEGIN, CASE and RECORD against END
#   selfcall    (28 December 2026) the name of a function without parameters read inside its own body: in Pascal
#               that is a call of the function, not the value it has been given. Aurora68 Sound's first build
#               wrote "GoodHead := ...; IF GoodHead THEN ...", which called GoodHead without end: the stack ran
#               out and the tool never opened its window (docs/28-lisa.md section 95)
#   guard       a condition with AND or OR that compares a name and also indexes with it: both sides are
#               worked out, so the comparison does not protect the index. Lines under {$R-} are left out.
#
# The eight-character check is Riptide's tests/lisa/names8.py. Exit status 1 for any of the first four; the
# guard check is a warning to read, and can be wrong. The build runs this before compiling (lisa-lpcc.sh,
# lisa-a68tools.sh).
#
#   pascheck.py [--unit UNIT.pas] FILE.pas ...
import re
import sys


def strip(text):
    """comments and strings blanked, lines kept"""
    out = []
    i = 0
    while i < len(text):
        c = text[i]
        if c == "'":
            j = text.index("'", i + 1)
            while text[j + 1:j + 2] == "'":
                j = text.index("'", j + 2)
            out.append("''")
            i = j + 1
        elif c == '{':
            j = text.index('}', i)
            out.append('\n' * text[i:j].count('\n') + ' ')
            i = j + 1
        else:
            out.append(c)
            i += 1
    return ''.join(out)


def comments(text):
    found = []
    i = 0
    line = 1
    while i < len(text):
        c = text[i]
        if c == '\n':
            line += 1
        if c == "'":
            j = text.index("'", i + 1)
            while text[j + 1:j + 2] == "'":
                j = text.index("'", j + 2)
            line += text[i:j].count('\n')
            i = j + 1
            continue
        if c == '{':
            j = text.find('}', i)
            if j < 0:
                found.append('line %d: a comment that never ends' % line)
                break
            if '{' in text[i + 1:j]:
                found.append('line %d: a { inside a comment' % line)
            line += text[i:j].count('\n')
            i = j + 1
            continue
        if c == '}':
            found.append('line %d: a } outside a comment' % line)
        i += 1
    toks = re.findall(r'[A-Za-z_]\w*', strip(text).upper())
    opened = sum(1 for t in toks if t in ('BEGIN', 'CASE', 'RECORD'))
    if 'INTERFACE' in toks:
        opened += 1                                 # a unit's own END.
    if opened != toks.count('END'):
        found.append('BEGIN, CASE and RECORD %d, END %d' % (opened, toks.count('END')))
    return found


def tokens(code):
    out = []
    for no, line in enumerate(code.split('\n'), 1):
        for t in re.findall(r"[A-Za-z_]\w*|:=|[;:=(),\[\]]", line):
            out.append((t, no))
    return out


def outer_names(code):
    """{name: [(line, kind)]} at the outer level, and the routines' names"""
    decl = {}
    toks = tokens(code)
    depth = 0
    stack = 0
    section = None
    in_impl = False
    is_unit = re.search(r'(?i)\bINTERFACE\b', code) is not None
    i = 0
    while i < len(toks):
        t, no = toks[i]
        u = t.upper()
        if u == 'IMPLEMENTATION':
            in_impl = True
        if u in ('PROCEDURE', 'FUNCTION') and depth == 0:
            name = toks[i + 1][0]
            j = i + 2
            par = 0
            while j < len(toks):
                if toks[j][0] == '(':
                    par += 1
                elif toks[j][0] == ')':
                    par -= 1
                elif toks[j][0] == ';' and par == 0:
                    break
                j += 1
            nxt = toks[j + 1][0].upper() if j + 1 < len(toks) else ''
            fwd = nxt in ('FORWARD', 'EXTERNAL')
            if stack == 0:
                kind = 'fwd' if fwd else ('impl' if in_impl or not is_unit else 'interface')
                decl.setdefault(name.lower(), []).append((no, kind))
            if not fwd and (in_impl or not is_unit or stack > 0):
                stack += 1
            section = None
            i = j + 1
            continue
        if u in ('CONST', 'TYPE', 'VAR', 'LABEL') and depth == 0:
            section = u
        elif u in ('BEGIN', 'CASE', 'RECORD'):
            if u == 'BEGIN' and depth == 0:
                section = None
            depth += 1
        elif u == 'END':
            depth -= 1
            if depth == 0 and stack:
                stack -= 1
        elif section and depth == 0 and stack == 0:
            nx = toks[i + 1][0] if i + 1 < len(toks) else ''
            prev = toks[i - 1][0].upper() if i else ''
            if prev in (';', 'CONST', 'TYPE', 'VAR', ','):
                if (section in ('CONST', 'TYPE') and nx == '=') or (section == 'VAR' and nx in (':', ',')):
                    decl.setdefault(t.lower(), []).append((no, section))
        i += 1
    return decl


def duplicates(code):
    found = []
    for name, where in sorted(outer_names(code).items()):
        real = [w for w in where if w[1] != 'fwd']
        kinds = [k for _, k in real]
        if len(real) > 1 and not (len(real) == 2 and 'interface' in kinds and 'impl' in kinds):
            found.append('%s declared %d times (lines %s)' % (name, len(real), ', '.join(str(n) for n, _ in real)))
    return found


def shadows(code, outer):
    found = []
    routines = {n[:8] for n, w in outer.items() if any(k in ('decl', 'impl', 'interface', 'fwd') for _, k in w)}
    pattern = r'(?ims)^\s*(PROCEDURE|FUNCTION)\s+(\w+)\s*(\(([^)]*)\))?[^;]*;(.*?)^\s*BEGIN\b'
    for m in re.finditer(pattern, code):
        name = m.group(2)
        if re.match(r'(?is)\s*(FORWARD|EXTERNAL)\b', m.group(5)):
            continue                                # a declaration only: its parameters are names alone
        line = code[:m.start()].count('\n') + 1
        # a routine can be called only after its declaration (or a FORWARD one): those are the ones hidden
        before = {n[:8] for n, w in outer.items() if any(k in ('decl', 'impl', 'interface', 'fwd') and at < line
                                                         for at, k in w)}
        names = set()
        for part in (m.group(4) or '').split(';'):
            part = re.sub(r'(?i)\bVAR\b', '', part)
            if ':' in part:
                names |= {x.strip() for x in part.split(':')[0].split(',') if x.strip()}
        local = re.search(r'(?is)\bVAR\b(.*)', m.group(5))
        if local:
            for piece in local.group(1).split(';'):
                if ':' in piece:
                    names |= {x.strip() for x in piece.split(':')[0].split(',') if re.match(r'^\w+$', x.strip())}
        for n in sorted(names):
            if n[:8].lower() in routines and n[:8].lower() in before and n[:8].lower() != name[:8].lower():
                found.append('line %d: %s in %s has the name of a routine' % (line, n, name))
    return found


def selfcalls(code):
    found = []
    toks = tokens(code)
    for i, (t, no) in enumerate(toks):
        if t.upper() != 'FUNCTION' or i + 2 >= len(toks):
            continue
        given = toks[i + 1][0]
        name = given.upper()
        j = i + 2
        if toks[j][0] == '(':
            continue                                # with parameters: a call needs them, so a read is no call
        while j < len(toks) and toks[j][0] != ';':
            j += 1
        if j + 1 < len(toks) and toks[j + 1][0].upper() in ('FORWARD', 'EXTERNAL'):
            continue
        # the body: nested routines' blocks first, then its own; the scan ends with its own block's END
        depth = 0
        blocks = 0
        nested = 0
        k = j + 1
        while k < len(toks):
            u = toks[k][0].upper()
            if u in ('PROCEDURE', 'FUNCTION') and depth == 0:
                m = k + 2
                while m < len(toks) and toks[m][0] != ';':
                    m += 1
                if not (m + 1 < len(toks) and toks[m + 1][0].upper() in ('FORWARD', 'EXTERNAL')):
                    nested += 1
            elif u in ('BEGIN', 'CASE', 'RECORD'):
                depth += 1
            elif u == 'END':
                depth -= 1
                if depth == 0:
                    blocks += 1
                    if blocks > nested:
                        break
            elif u == name and depth > 0 and (k + 1 >= len(toks) or toks[k + 1][0] != ':='):
                found.append('line %d: %s is read inside its own body: that calls %s again' % (toks[k][1], given,
                                                                                                given))
            k += 1
    return found


def guards(text, code):
    found = []
    checked = True
    raw = text.split('\n')
    for no, line in enumerate(code.split('\n'), 1):
        if '{$R-}' in raw[no - 1].replace(' ', ''):
            checked = False
        if '{$R+}' in raw[no - 1].replace(' ', ''):
            checked = True
        m = re.search(r'(?i)\b(IF|WHILE|UNTIL)\b(.*?)(\bTHEN\b|\bDO\b|;|$)', line)
        if not checked or not m:
            continue
        cond = m.group(2)                           # the condition alone, not what it guards
        if not re.search(r'(?i)\b(AND|OR)\b', cond):
            continue
        compared = set(re.findall(r'(\w+)\s*(?:<>|<=|>=|=|<|>)\s*\w', cond))
        compared |= set(re.findall(r'\w\s*(?:<>|<=|>=|=|<|>)\s*(\w+)', cond))
        for index in re.findall(r'\[([^\]]*)\]', cond):
            # an index that steps from the name compared: the comparison was meant to keep it in bounds
            used = set(re.findall(r'([A-Za-z_]\w*)\s*[-+]', index)) | set(re.findall(r'[-+]\s*([A-Za-z_]\w*)', index))
            both = {u for u in used if u in compared}
            if both:
                found.append('line %d: %s is compared and used as an index in one condition (both sides are '
                             'worked out): %s' % (no, ', '.join(sorted(both)), raw[no - 1].strip()))
                break
    return found


def main(argv):
    unit = None
    files = []
    i = 1
    while i < len(argv):
        if argv[i] == '--unit' and i + 1 < len(argv):
            unit = argv[i + 1]
            i += 2
        else:
            files.append(argv[i])
            i += 1
    if not files:
        sys.stderr.write('usage: pascheck.py [--unit UNIT.pas] FILE.pas ...\n')
        return 2
    extra = {}
    if unit:
        ucode = strip(open(unit).read())
        cut = re.search(r'(?i)\bIMPLEMENTATION\b', ucode)
        extra = outer_names(ucode[:cut.start()] if cut else ucode)
    bad = 0
    for path in files:
        text = open(path).read()
        code = strip(text)
        outer = dict(extra)
        for k, v in outer_names(code).items():
            outer.setdefault(k, []).extend(v)
        errors = comments(text) + duplicates(code) + shadows(code, outer) + selfcalls(code)
        warnings = guards(text, code)
        for e in errors:
            print('%s: %s' % (path, e))
        for w in warnings:
            print('%s: warning: %s' % (path, w))
        if errors:
            bad = 1
        elif not warnings:
            print('%s: ok' % path)
    return bad


if __name__ == '__main__':
    sys.exit(main(sys.argv))
