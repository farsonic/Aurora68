#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
#
# lisasrc.py - prepares the Lisa OS source release for the Workshop and plans what to compile, for the
# one-command build (docs/29-lisa-source.md, sections 3 and 8; docs/28-lisa.md, section 19).
#
# Backstory (14 December 2026). Written for this project once the Workshop had compiled a unit of the release
# copied onto its ProFile. The release holds each Lisa file as a host file named as the Lisa named it, with the
# first "/" of the Lisa name written as "-" and ".unix.txt" added ("source-fsinit.text.unix.txt" was
# SOURCE/FSINIT.TEXT; Lisa names ignore case). Its text is the Lisa's own characters, one byte each, lines ending
# in LF, with an $FF after the last; lisatext.py --bytes makes .TEXT files of them.
#
# The plan is worked out from the source the way a reader would, not from Apple's lists: a Pascal file that starts
# a UNIT or a PROGRAM is compiled (the programs after every unit), an assembler file with .PROC, .FUNC or .DEF
# lines is assembled, and the rest are included by
# those. The units are put in the order their USES clauses need (Lisa Pascal reads the first eight characters of
# a name). Each object is named OBJECT/ and the source's name, which is what the sources' own $U lines ask for;
# the one exception found is SOURCE/VOLCHK, whose object the others call OBJECT/VOLCHECK. Nothing from Apple is
# kept in this repository, and nothing here quotes it.
#
#   lisasrc.py prepare OUT [--edits RULES]... [--no-names] DIR...
#                                     each DIR's files to OUT/files/ as .TEXT files, and OUT/list.txt for
#                                     lisaput.py --list (a name found twice is taken from the first DIR), with
#                                     the changes of each RULES file made (lisaedit.py); --no-names starts each
#                                     unit and program with {$D-}, so no procedure names go into the code
#   lisasrc.py plan DIR...            "comp SOURCE OBJECT" and "assemb SOURCE OBJECT" lines, in build order
#   lisasrc.py script PLAN OUT.lsc    a lisarun script that has the Workshop compile or assemble each line of
#                                     PLAN with the release's BUILD/COMP and BUILD/ASSEMB exec files, saves the
#                                     screen after each as ${OUT}/NN-NAME.pbm, and turns the Lisa off
import os
import re
import sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import lisaedit  # noqa: E402
import lisatext  # noqa: E402

SUFFIX = '.unix.txt'
OBJECT_NAMES = {'VOLCHK': 'VOLCHECK'}
CLEAR = '20'            # the numeric keypad's Clear key: leaves the compiler at an error


def lisa_name(host_name):
    """SOURCE/FSINIT.TEXT for source-fsinit.text.unix.txt; None for a file that is not one of the release's."""
    if not host_name.endswith(SUFFIX):
        return None
    base = host_name[:-len(SUFFIX)]
    if '-' in base:
        prefix, rest = base.split('-', 1)
        base = prefix + '/' + rest
    return base.upper()


def release_files(dirs):
    """(Lisa name, host path) for each file of the release in dirs, the first of a name only."""
    seen = set()
    for d in dirs:
        for f in sorted(os.listdir(d)):
            name = lisa_name(f)
            if name and name not in seen and len(name) <= 32:
                seen.add(name)
                yield name, os.path.join(d, f)


def compiled(lines):
    """True for a Pascal file that starts a UNIT or a PROGRAM (one that plan() compiles)."""
    code = strip_comments('\n'.join(lines))
    return bool(re.search(r'^\s*(unit|program)\s+\w+\s*;', code, re.I | re.M))


def prepare(out, dirs, edits=None, names=True):
    """The release's files as .TEXT files under their Lisa names, with our edit rules (lisaedit.py) made; with
    names False, each file compiled starts with the option that leaves procedure names out of the code."""
    edits = dict(edits or {})
    os.makedirs(os.path.join(out, 'files'), exist_ok=True)
    count = changed = 0
    with open(os.path.join(out, 'list.txt'), 'w') as listing:
        for name, path in release_files(dirs):
            lines = lisaedit.release_lines(path)
            if name in edits:
                lines = lisaedit.apply(name, lines, edits.pop(name))
                changed += 1
            if not names and name.endswith('.TEXT') and compiled(lines):
                lines = ['{$D-}'] + lines
            target = os.path.join(out, 'files', name.replace('/', '_'))
            with open(target, 'wb') as f:
                f.write(lisatext.to_lisa(lines))
            listing.write('%s\t%s\n' % (name, target))
            count += 1
    if edits:
        raise lisaedit.EditError('no file for the rules for %s' % ', '.join(sorted(edits)))
    print('lisasrc: %d files prepared in %s%s' % (count, out, ', %d changed by our rules' % changed if changed else ''))


def strip_comments(text):
    text = re.sub(r'\{[^}]*\}', ' ', text)
    return re.sub(r'\(\*.*?\*\)', ' ', text, flags=re.S)


def plan(dirs):
    units = {}
    programs = []
    assembled = []
    for name, path in release_files(dirs):
        if not name.endswith('.TEXT'):
            continue
        with open(path, 'rb') as f:
            text = f.read().decode('mac_roman')
        source = name[:-len('.TEXT')]
        short = source.split('/', 1)[-1]
        obj = 'OBJECT/' + OBJECT_NAMES.get(short, short)
        code = strip_comments(text)
        unit = re.search(r'^\s*unit\s+(\w+)\s*;', code, re.I | re.M)
        if unit:
            uses = re.search(r'\buses\b(.*?);', code, re.I | re.S)
            needs = [u.strip().lower()[:8] for u in uses.group(1).split(',')] if uses else []
            units[unit.group(1).lower()[:8]] = (source, obj, needs)
        elif re.search(r'^\s*program\s+\w+\s*;', code, re.I | re.M):
            programs.append((source, obj))
        elif re.search(r'^\s*\.(proc|func|def)\b', text, re.I | re.M):
            assembled.append((source, obj))
    order, done = [], set()

    def visit(unit):
        if unit in done or unit not in units:
            return
        done.add(unit)
        for need in units[unit][2]:
            visit(need)
        order.append(unit)

    for unit in sorted(units):
        visit(unit)
    lines = ['comp %s %s' % units[u][:2] for u in order]
    lines += ['comp %s %s' % p for p in programs]
    lines += ['assemb %s %s' % a for a in assembled]
    return lines


def script(plan_lines):
    out = ['# made by tools/lisa/lisasrc.py script', 'busy 300', 'idle 5 900']
    for n, line in enumerate(plan_lines, 1):
        kind, source, obj = line.split()[:3]
        out += ['log %s %s %s' % (kind, source, obj), 'type R', 'idle 3 300']
        if kind == 'comp':
            out.append('type <BUILD/COMP(%s,%s,INTRINSIC.LIB)\\n' % (source, obj))
        else:
            out.append('type <BUILD/ASSEMB(%s,%s)\\n' % (source, obj))
        out += ['idle 6 3600', 'shot ${OUT}/%02d-%s.pbm' % (n, obj.split('/')[-1]), 'key ' + CLEAR, 'idle 3 300']
    out += ['log Quit, Yes, Power_off', 'type Q', 'idle 3 300', 'type Y', 'idle 3 300', 'type P', 'off 300',
            'end']
    return '\n'.join(out) + '\n'


def main(argv):
    if len(argv) >= 4 and argv[1] == 'prepare':
        args, edits, names = argv[3:], {}, True
        try:
            while args and args[0] in ('--edits', '--no-names'):
                if args[0] == '--no-names':
                    names = False
                    args = args[1:]
                    continue
                for name, rules in lisaedit.load(args[1]).items():
                    edits.setdefault(name, []).extend(rules)
                args = args[2:]
            prepare(argv[2], args, edits, names)
        except lisaedit.EditError as e:
            print('lisasrc: %s' % e, file=sys.stderr)
            return 1
        return 0
    if len(argv) >= 3 and argv[1] == 'plan':
        print('\n'.join(plan(argv[2:])))
        return 0
    if len(argv) == 4 and argv[1] == 'script':
        with open(argv[2]) as f:
            lines = [line for line in f.read().splitlines() if line.strip() and not line.startswith('#')]
        with open(argv[3], 'w') as f:
            f.write(script(lines))
        return 0
    sys.stderr.write('usage: lisasrc.py prepare OUT [--edits RULES]... [--no-names] DIR... | plan DIR... | script PLAN OUT.lsc\n')
    return 2


if __name__ == '__main__':
    sys.exit(main(sys.argv))
