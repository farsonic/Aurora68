#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
#
# lisalib.py - plans the build of the Lisa's first system library, SYS1LIB, from the owner's copy of Apple's
# source release, for tools/lisa/lisa-syslib.sh (docs/28-lisa.md, section 38).
#
# Backstory (14 December 2026). The kernel, the low-level drivers and the Clock were built from source by then;
# everything that draws on the screen is in SYS1LIB (LisaGraf, the fonts, the windows, the menus, the alerts),
# and the screen's size is fixed in it, so the owner's wish for other screen sizes needs this library built.
# The release has lost the exec files that compiled and linked it. What it still has says enough: the link
# map of Apple's own build lists the 71 files in order ("Linkmaps and Misc. 3.0", LINKMAP-SYS1LIB), the exec
# file that assembled the assembly files gives each its segment (BUILD/MAKE/ASYS1LIB), and the installer's
# cut-down library gives the linker's map from the sources' segment names to the library's 23
# (APIN/LINK/SYSLIB). This reads those three from the owner's copy, so the lists themselves are not kept
# here, finds each source, puts the Pascal units in the order their USES clauses need, and writes the
# Workshop's orders. Nothing of Apple's text is in this file or goes into the repository.
#
#   lisalib.py prepare TOP OUT [--edits RULES]...
#       TOP is the release (the folder holding LISA_OS). Into OUT: files/ (each source needed, a .TEXT file
#       under its Lisa name), list.txt (for lisaput.py --list), plan.txt (a line for each step: "comp SOURCE
#       OBJECT", "assemb SOURCE OBJECT SEGMENT|-"), inputs.txt (the link's inputs in Apple's order) and
#       maps.txt (the linker's segment map, "FROM TO" lines)
#   lisalib.py script PLAN OUT.lsc [FIRST LAST]
#       a lisarun script that has the Workshop do the plan's steps (all, or the FIRST to the LAST) with the
#       release's BUILD/COMP and BUILD/ASSEMB, saving the screen after each
#   lisalib.py linkscript INPUTS MAPS OUT.lsc OUTPUT LISTING
#       a lisarun script that has the Workshop's Linker make the library OUTPUT from the inputs with the
#       segment map, as an intrinsic library (the dialogue is the one the release's exec file for the Toolkit's
#       library has), and write its link map to LISTING
#   lisalib.py sizes TOP OURS
#       compares the segments of our library and their sizes, as the Linker's listing gives them (OURS, a host
#       text file), with those in Apple's own listing of the same link in the release. Exit status 0 when
#       they are the same
#   lisalib.py filenumber DIRECTORY NAME
#       the number a library directory (an INTRINSIC.LIB) gives the library file NAME
#   lisalib.py installscript NUMBER DIRECTORY NEW LIBRARY NAME OUT.lsc
#       a lisarun script that has the Workshop's IUManager read DIRECTORY, take the library file LIBRARY as
#       file NUMBER in place of NAME, install it, put NAME back and write the directory NEW
#   lisalib.py fixmove OBJECT OUT
#       Apple's build ran a small program over LIBQD/LINES.OBJ after assembling it: the assembler takes MOVE
#       for an instruction, so the source names a routine MQVE and the name is put right in the object's
#       first 1,024 bytes afterwards. This does the same to a copy of the object
import os
import re
import sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import lisaedit  # noqa: E402
import lisasrc  # noqa: E402
import lisatext  # noqa: E402

LINK_MAP = 'LISA_OS/Linkmaps and Misc. 3.0/linkmap-sys1lib.TEXT.unix.txt'
ASSEMBLE_LIST = 'LISA_OS/BUILD/BUILD-MAKE-ASYS1LIB.TEXT.unix.txt'
SEGMENT_MAP = 'LISA_OS/APIN/APIN-LINK-SYSLIB.TEXT.unix.txt'
# an input whose source has another name: the International unit's object is called INTRLIBP
SOURCE_NAMES = {'LIBIN/INTRLIBP': 'LIBIN/INTRLIB'}
# units the library's own use that are not part of it; compiled first, for their interfaces
OUTSIDE = ('LIBOS/SYSCALL', 'LIBOS/PSYSCALL', 'LIBPL/UCLASCAL')
# the sources' segment names that the installer's map does not carry (its cut-down library leaves that unit
# out): where its routines are in the link map of Apple's build
MORE_MAPS = (('UTMain', 'UT'), ('UTWrite', 'UT'))
# the release's exec files that compile a unit and assemble a file
EXEC_FILES = ('BUILD/COMP', 'BUILD/ASSEMB')
CLEAR = '20'


class PlanError(Exception):
    pass


def read(path):
    with open(path, 'rb') as f:
        return f.read().decode('mac_roman')


def find_file(top, relative):
    """the release's file whatever the case of its folders' and its own name"""
    path = top
    for part in relative.split('/'):
        found = [n for n in os.listdir(path) if n.lower() == part.lower()]
        if not found:
            raise PlanError('%s is not in the release (looked for %s)' % (relative, part))
        path = os.path.join(path, found[0])
    return path


def link_inputs(top):
    names = []
    for line in read(find_file(top, LINK_MAP)).splitlines():
        m = re.match(r'\s*Reading file:\s*(\S+)\.OBJ\s*$', line, re.I)
        if m and not m.group(1).startswith('-'):
            names.append(m.group(1).upper())
    if not names:
        raise PlanError('the link map names no input files')
    return names


def assemble_segments(top):
    segments = {}
    for line in read(find_file(top, ASSEMBLE_LIST)).splitlines():
        m = re.match(r'\s*\$SUBMIT\s+build/assemb\(\s*([^,)\s]+)\s*,\s*,\s*(\w+)\s*\)', line, re.I)
        if m:
            segments[m.group(1).upper()] = m.group(2)
    return segments


def segment_maps(top):
    maps = []
    for line in read(find_file(top, SEGMENT_MAP)).splitlines():
        m = re.match(r'\s*\+m\s+(\S+)\s+(\S+)\s*$', line, re.I)
        if m:
            maps.append((m.group(1), m.group(2)))
    return maps + list(MORE_MAPS)


def library_files(top):
    """{Lisa name without .TEXT: host path} for every file of the release's library folders"""
    libs = find_file(top, 'LISA_OS/LIBS')
    dirs = [os.path.join(libs, d) for d in sorted(os.listdir(libs)) if os.path.isdir(os.path.join(libs, d))]
    files = {}
    for name, path in lisasrc.release_files(dirs):
        if name.endswith('.TEXT'):
            files[name[:-len('.TEXT')]] = path
    return files


def path_name(text):
    """LIBQD/GRAFTYPES for 'libqd/GRAFTYPES.TEXT', 'libqd/Storage.obj' or 'libqd/Storage'"""
    name = text.strip().upper()
    for ending in ('.TEXT', '.OBJ'):
        if name.endswith(ending):
            name = name[:-len(ending)]
    return name


def includes(text):
    found = [path_name(m) for m in re.findall(r'(?:\{|\(\*)\$I\s+([^}\s*]+)', text, re.I)]
    found += [path_name(m) for m in re.findall(r'^\s*\.INCLUDE\s+(\S+)', text, re.I | re.M)]
    return found


def uses(text):
    return [path_name(m) for m in re.findall(r'(?:\{|\(\*)\$U\s+([^}\s*]+)', text, re.I)]


def is_assembly(text):
    return bool(re.search(r'^\s*\.(proc|func|def|seg)\b', text, re.I | re.M)) and \
        not re.search(r'^\s*(unit|program)\b', lisasrc.strip_comments(text), re.I | re.M)


def plan(top):
    files = library_files(top)
    inputs = link_inputs(top)
    segments = assemble_segments(top)
    needed = {}             # Lisa name -> host path, of every file to put on the ProFile
    steps = {}              # object name -> (kind, source name, [object names it needs])

    def take(name):
        if name not in files:
            raise PlanError('no source for %s in the release' % name)
        if name in needed:
            return read(files[name])
        needed[name] = files[name]
        text = read(files[name])
        for inc in includes(text):
            if inc in files:
                take(inc)
        return text

    for obj in list(OUTSIDE) + inputs:
        source = SOURCE_NAMES.get(obj, obj)
        text = take(source)
        whole = text + ''.join(read(files[i]) for i in includes(text) if i in files)
        if is_assembly(text):
            steps[obj] = ('assemb', source, [])
        else:
            steps[obj] = ('comp', source, [u for u in uses(whole) if u != obj])
    # a unit that another names by a path of its own (the kernel's OBJECT/ for one of the outside units) is
    # compiled a second time under that name
    for kind, source, needs in list(steps.values()):
        for need in needs:
            same = [o for o in steps if o.split('/')[-1] == need.split('/')[-1]]
            if need not in steps and same:
                steps[need] = steps[same[0]]
    order, done = [], set()

    def visit(obj, trail=()):
        if obj in done or obj not in steps:
            return
        if obj in trail:
            raise PlanError('the units use each other in a circle: %s' % ' '.join(trail + (obj,)))
        for need in steps[obj][2]:
            visit(need, trail + (obj,))
        done.add(obj)
        order.append(obj)

    for obj in list(OUTSIDE) + inputs:
        if steps[obj][0] == 'comp':
            visit(obj)
    lines = ['comp %s %s' % (steps[o][1], o) for o in order]
    for obj in inputs:
        if steps[obj][0] == 'assemb':
            lines.append('assemb %s %s %s' % (steps[obj][1], obj, segments.get(obj, '-')))
    return needed, lines, inputs


def prepare(top, out, edits):
    needed, lines, inputs = plan(top)
    for name in EXEC_FILES:
        needed[name] = find_file(top, 'LISA_OS/BUILD/%s.TEXT.unix.txt' % name.replace('/', '-'))
    edits = dict(edits)
    os.makedirs(os.path.join(out, 'files'), exist_ok=True)
    changed = 0
    with open(os.path.join(out, 'list.txt'), 'w') as listing:
        for name in sorted(needed):
            text = lisaedit.release_lines(needed[name])
            full = name + '.TEXT'
            if full in edits:
                text = lisaedit.apply(full, text, edits.pop(full))
                changed += 1
            target = os.path.join(out, 'files', full.replace('/', '_'))
            with open(target, 'wb') as f:
                f.write(lisatext.to_lisa(text))
            listing.write('%s\t%s\n' % (full, target))
    if edits:
        raise lisaedit.EditError('no file for the rules for %s' % ', '.join(sorted(edits)))
    with open(os.path.join(out, 'plan.txt'), 'w') as f:
        f.write('\n'.join(lines) + '\n')
    with open(os.path.join(out, 'inputs.txt'), 'w') as f:
        f.write('\n'.join(inputs) + '\n')
    with open(os.path.join(out, 'maps.txt'), 'w') as f:
        f.write(''.join('%s %s\n' % pair for pair in segment_maps(top)))
    comps = sum(1 for line in lines if line.startswith('comp'))
    print('lisalib: %d files prepared in %s%s; %d units to compile, %d files to assemble, %d inputs to link'
          % (len(needed), out, ', %d changed by our rules' % changed if changed else '', comps, len(lines) - comps,
             len(inputs)))


def script(plan_lines, first, last):
    out = ['# made by tools/lisa/lisalib.py script', 'busy 300', 'idle 5 900']
    for n, line in enumerate(plan_lines, 1):
        if n < first or n > last:
            continue
        kind, source, obj = line.split()[:3]
        out += ['log %s %s %s' % (kind, source, obj), 'type R', 'idle 3 300']
        if kind == 'comp':
            out.append('type <BUILD/COMP(%s,%s,INTRINSIC.LIB)\\n' % (source, obj))
        else:
            out.append('type <BUILD/ASSEMB(%s,%s)\\n' % (source, obj))
        out += ['idle 6 3600', 'shot ${OUT}/%02d-%s.pbm' % (n, obj.replace('/', '-')), 'key ' + CLEAR, 'idle 3 300']
    out += ['log Quit, Yes, Power_off', 'type Q', 'idle 3 300', 'type Y', 'idle 3 300', 'type P', 'off 300', 'end']
    return '\n'.join(out) + '\n'


def link_script(inputs, maps, output, listing):
    out = ['# made by tools/lisa/lisalib.py linkscript', 'busy 300', 'idle 5 900', 'log link %s' % output,
           'type L', 'idle 3 300', 'type ?\\n', 'idle 2 300', 'type +i\\n']
    out += ['type +M %s %s\\n' % pair for pair in maps]
    out += ['type \\n', 'idle 2 300']
    for name in inputs + ['IOSPASLIB']:
        out += ['type %s\\n' % name, 'idle 2 600']
    out += ['type \\n', 'idle 2 300', 'type %s\\n' % listing, 'idle 2 300', 'type %s\\n' % output, 'idle 8 3600',
            'shot ${OUT}/link.pbm', 'key ' + CLEAR, 'idle 3 300',
            'log Quit, Yes, Power_off', 'type Q', 'idle 3 300', 'type Y', 'idle 3 300', 'type P', 'off 300', 'end']
    return '\n'.join(out) + '\n'


def segment_sizes(text):
    """[(segment, size)] from a Linker listing's lines 'Linking segment: NAME ... size: N', in their order"""
    return [(m.group(1).upper(), int(m.group(2))) for m in
            re.finditer(r'Linking segment:\s*(\S+).*?size:\s*(\d+)', text.replace('\r', '\n'))]


def sizes(top, ours):
    a, b = segment_sizes(read(find_file(top, LINK_MAP))), segment_sizes(ours)
    if not a:
        raise PlanError("Apple's link map names no segments")
    same = sorted(a) == sorted(b)
    print('lisalib: %d segments, %d bytes of code; Apple\'s link of this library: %d segments, %d bytes: %s'
          % (len(b), sum(n for _, n in b), len(a), sum(n for _, n in a),
             'each segment is the size of Apple\'s' if same else 'NOT the same'))
    if not same:
        theirs = dict(a)
        for name, size in b:
            if theirs.get(name) != size:
                print('  %-8s %6d  (Apple\'s: %s)' % (name, size, theirs.get(name, 'none')))
        for name in sorted(set(theirs) - set(n for n, _ in b)):
            print('  %-8s   none  (Apple\'s: %d)' % (name, theirs[name]))
    return 0 if same else 1


def file_number(directory, name):
    """a directory's file table is a run of names, each after a byte with its length, in the files' order"""
    names = [m.group(1) for m in re.finditer(rb'[\x05-\x20]([!-~]+\.OBJ) ?', directory)]
    wanted = name.upper().encode('latin-1')
    for n, found in enumerate(names, 1):
        if found.upper() == wanted or found.upper().endswith(b'-' + wanted):
            return n
    raise PlanError('the directory names no library file %s' % name)


def install_script(number, directory, new, library, name):
    change = ['type C', 'idle 3 300', 'type %d\\n' % number, 'idle 3 300']
    out = ['# made by tools/lisa/lisalib.py installscript', 'busy 300', 'idle 5 900', 'log IUManager',
           'type R', 'idle 3 300', 'type IUMANAGER\\n', 'idle 5 600', 'type %s\\n' % directory, 'idle 4 300',
           'type %s\\n' % new, 'idle 4 300']
    out += change + ['type %s\\n' % library, 'idle 4 300', 'type I', 'idle 3 300', 'type %d\\n' % number,
                     'idle 6 900', 'shot ${OUT}/install-1.pbm']
    out += change + ['type %s\\n' % name, 'idle 4 300', 'type L', 'idle 4 300', 'shot ${OUT}/install-2.pbm',
                     'type Q', 'idle 4 300', 'type Y', 'idle 6 600', 'shot ${OUT}/install-3.pbm',
                     'log Quit, Yes, Power_off', 'type Q', 'idle 3 300', 'type Y', 'idle 3 300', 'type P', 'off 300',
                     'end']
    return '\n'.join(out) + '\n'


def fixmove(data):
    head = data[:1024]
    if b'MQVE' not in head:
        raise PlanError('the object does not name MQVE in its first 1,024 bytes')
    return head.replace(b'MQVE', b'MOVE') + data[1024:]


def main(argv):
    try:
        if len(argv) >= 4 and argv[1] == 'prepare':
            args, edits = argv[4:], {}
            while args:
                if args[0] != '--edits' or len(args) < 2:
                    raise PlanError('prepare TOP OUT [--edits RULES]...')
                for name, rules in lisaedit.load(args[1]).items():
                    edits.setdefault(name, []).extend(rules)
                args = args[2:]
            prepare(argv[2], argv[3], edits)
            return 0
        if len(argv) in (4, 6) and argv[1] == 'script':
            with open(argv[2]) as f:
                lines = [line for line in f.read().splitlines() if line.strip() and not line.startswith('#')]
            first, last = (int(argv[4]), int(argv[5])) if len(argv) == 6 else (1, len(lines))
            with open(argv[3], 'w') as f:
                f.write(script(lines, first, last))
            return 0
        if len(argv) == 7 and argv[1] == 'linkscript':
            with open(argv[2]) as f:
                inputs = f.read().split()
            with open(argv[3]) as f:
                maps = [tuple(line.split()) for line in f.read().splitlines() if line.strip()]
            with open(argv[4], 'w') as f:
                f.write(link_script(inputs, maps, argv[5], argv[6]))
            return 0
        if len(argv) == 4 and argv[1] == 'sizes':
            return sizes(argv[2], read(argv[3]))
        if len(argv) == 4 and argv[1] == 'filenumber':
            with open(argv[2], 'rb') as f:
                print(file_number(f.read(), argv[3]))
            return 0
        if len(argv) == 8 and argv[1] == 'installscript':
            with open(argv[7], 'w') as f:
                f.write(install_script(int(argv[2]), argv[3], argv[4], argv[5], argv[6]))
            return 0
        if len(argv) == 4 and argv[1] == 'fixmove':
            with open(argv[2], 'rb') as f:
                data = f.read()
            with open(argv[3], 'wb') as f:
                f.write(fixmove(data))
            return 0
    except (PlanError, lisaedit.EditError, OSError) as e:
        print('lisalib: %s' % e, file=sys.stderr)
        return 1
    sys.stderr.write('usage: lisalib.py prepare TOP OUT [--edits RULES]... | script PLAN OUT.lsc [FIRST LAST] | '
                     'linkscript INPUTS MAPS OUT.lsc OUTPUT LISTING | sizes TOP OURS | filenumber DIRECTORY NAME | '
                     'installscript NUMBER DIRECTORY NEW LIBRARY NAME OUT.lsc | fixmove OBJECT OUT\n')
    return 2


if __name__ == '__main__':
    sys.exit(main(sys.argv))
