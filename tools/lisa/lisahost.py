#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
#
# lisahost.py - compiles, assembles and links Lisa programs on the build computer itself, with the Lisa Pascal
# cross compiler (TorZidan's LisaPascalCrossCompiler, "lpcc": its compiler, assembler and linker), where the
# one-command build used to start the Lisa Workshop in lisarun for each step (docs/29-lisa-source.md, section 11).
#
# Backstory (15 December 2026). The owner asked for the build to use the cross compiler for the kernel's patching
# and for making the disk, and to install it when it is missing. Tried first on the kernel exactly as
# tools/lisa/lisa-osbuild.sh prepares it (the release's files with our rules made, under their Lisa names): the
# 62 units compiled and the 34 assembly files assembled in seventeen seconds, and after the segment table each of
# the 92 objects was the same, byte for byte, as the one the Workshop had made of the same files; SYSTEM.OS and
# SYSTEM.LLD linked from them were the same as the Workshop's links too (and the jump table the same, 502
# 3a5f6007ce3344d9). The four units the Workshop cannot compile either (LDLFS, LOADER, CDCONFIG, KEYBOARD: not
# part of the kernel) fail here as there. The cross compiler needs the Workshop's libraries as its "boot volume";
# they are taken here from the owner's own Workshop disks, where they are plain files (the checkout carries
# copies of its own, which are not used, as tools/lisa/lisa-lpcc.sh did not use them). lpcc is GPL-3.0: it is a
# separate program this one starts, fetched by tools/lisa/lisa-lpcc-get.sh, never copied here.
#
#   lisahost.py boot OUT DISK...           the Workshop's libraries from its disks 1 to 6 (DiskCopy 4.2 images,
#                                          known by their volume names; a folder is looked through) into OUT
#   lisahost.py tree LIST WORK             the files lisasrc.py prepare made (its list.txt) in WORK under their
#                                          Lisa names: SOURCE/FSINIT.TEXT as WORK/SOURCE/FSINIT.TEXT
#   lisahost.py make LPCC BOOT WORK PLAN MISSING
#                                          each line of a lisasrc.py plan ("comp SOURCE OBJECT" or "assemb SOURCE
#                                          OBJECT"), in WORK; the lines whose object was not made go to MISSING
#   lisahost.py link LPCC BOOT WORK OUT [--no-osdata] [--domain0] [-P] [-i] [-m MAP] INPUT...
#                                          the cross linker, in WORK, with the libraries in BOOT; OUT is a Lisa
#                                          name (OBJECT/SYSTEM.OS makes WORK/OBJECT/SYSTEM.OS.OBJ)
#   lisahost.py linklist FILE              the objects a link list (a Lisa .TEXT file) names, in its order
#   lisahost.py compile LPCC BOOT WORK SOURCE OBJECT    one unit or program (with the boot volume's INTRINSIC.LIB)
#   lisahost.py assemble LPCC BOOT WORK SOURCE OBJECT   one assembly file
#
# The logs are in WORK/logs. Python 3.10 or later (the cross compiler's own need); nothing but the standard
# library.
import os
import shutil
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import lisafs  # noqa: E402
import lisatext  # noqa: E402

# the Workshop's libraries, by the disk that holds the copy the Workshop's installation leaves on its ProFile
# (disk 1 has smaller Intrinsic.Lib and IOSPasLib.Obj of its own, for starting the installation)
LIBRARIES = {
    'Intrinsic.Lib': 2, 'IOSPasLib.Obj': 2, 'Sys1Lib.Obj': 4, 'ObjIOLib.Obj': 4, 'SULib.Obj': 4,
    'Sys2Lib.Obj': 6, 'PRLib.Obj': 6, 'SysCall.Obj': 6, 'IOSFPLib.Obj': 6, 'PasLibCall.Obj': 6,
    'OEMSysCall.Obj': 6,
}
NEEDED = ('Intrinsic.Lib', 'IOSPasLib.Obj', 'Sys1Lib.Obj', 'PRLib.Obj', 'SysCall.Obj')


class Failed(Exception):
    pass


def workshop_disks(paths):
    """{number: LisaVolume} for the Workshop 3.0 disks among paths (files, or folders looked through)."""
    files = []
    for p in paths:
        if os.path.isdir(p):
            files += [os.path.join(p, f) for f in sorted(os.listdir(p)) if not f.startswith('.')]
        else:
            files.append(p)
    disks = {}
    for f in files:
        if not os.path.isfile(f):
            continue
        try:
            vol = lisafs.LisaVolume(f)
        except (ValueError, KeyError, IndexError, OSError, ZeroDivisionError):
            continue
        words = vol.name.split()
        if vol.name.startswith('Workshop Pascal ') and len(words) == 4 and words[2].isdigit():
            disks.setdefault(int(words[2]), vol)
    return disks


def boot(out, paths):
    disks = workshop_disks(paths)
    os.makedirs(out, exist_ok=True)
    got = []
    for name, number in LIBRARIES.items():
        vol = disks.get(number)
        if vol is None:
            continue
        for fname, sfile, created, modified, length in vol.catalog():
            if fname.lower() == name.lower():
                with open(os.path.join(out, name), 'wb') as f:
                    f.write(vol.read_file(sfile, length))
                got.append(name)
                break
    lacking = [n for n in NEEDED if n not in got]
    if lacking:
        raise Failed('the Workshop disks (%s) did not give %s: disks 2, 4 and 6 of Workshop 3.0 are needed'
                     % (', '.join('%d' % n for n in sorted(disks)) or 'none found', ', '.join(lacking)))
    print('lisahost: %d of the Workshop\'s libraries in %s' % (len(got), out))


def tree(listing, work):
    count = 0
    with open(listing) as f:
        for line in f:
            if not line.strip():
                continue
            name, path = line.rstrip('\n').split('\t', 1)
            target = os.path.join(work, *name.split('/'))
            os.makedirs(os.path.dirname(target), exist_ok=True)
            shutil.copyfile(path, target)
            count += 1
    os.makedirs(os.path.join(work, 'OBJECT'), exist_ok=True)
    os.makedirs(os.path.join(work, 'logs'), exist_ok=True)
    print('lisahost: %d files in %s' % (count, work))


def tool(lpcc, *parts):
    path = os.path.join(lpcc, *parts)
    if not os.path.isfile(path):
        raise Failed('%s has no %s: it is not a checkout of the cross compiler (tools/lisa/lisa-lpcc-get.sh)'
                     % (lpcc, '/'.join(parts)))
    return path


def run(lpcc_tool, args, work, boot_dir, log):
    """Start one of the cross compiler's programs in WORK, with Python's -I, and its output in the log."""
    env = dict(os.environ, LISA_BOOT=os.path.abspath(boot_dir))
    os.makedirs(os.path.join(work, 'logs'), exist_ok=True)
    with open(os.path.join(work, 'logs', log), 'w') as f:
        r = subprocess.run([sys.executable, '-I', lpcc_tool] + args, cwd=work, env=env, stdin=subprocess.DEVNULL,
                           stdout=f, stderr=subprocess.STDOUT)
    return r.returncode


def objpath(work, name):
    return os.path.join(work, *(name.upper() + '.OBJ').split('/'))


def compile_one(lpcc, boot_dir, work, source, obj):
    out = objpath(work, obj)
    if os.path.exists(out):
        os.remove(out)
    log = obj.replace('/', '-') + '.log'
    run(tool(lpcc, 'pascal', 'lpc.py'), ['?', 'INTRINSIC.LIB', source, '', obj], work, boot_dir, log)
    with open(os.path.join(work, 'logs', log), errors='replace') as f:
        ok = 'no errors found' in f.read()
    return ok and os.path.exists(out)


def assemble_one(lpcc, boot_dir, work, source, obj):
    out = objpath(work, obj)
    if os.path.exists(out):
        os.remove(out)
    code = run(tool(lpcc, 'assembler', 'assembler.py'), [source, '', obj], work, boot_dir,
               obj.replace('/', '-') + '.log')
    return code == 0 and os.path.exists(out)


def make(lpcc, boot_dir, work, plan, missing):
    made = failed = 0
    with open(plan) as f, open(missing, 'w') as m:
        for line in f:
            words = line.split()
            if len(words) < 3 or words[0].startswith('#'):
                continue
            kind, source, obj = words[:3]
            step = compile_one if kind == 'comp' else assemble_one
            if step(lpcc, boot_dir, work, source, obj):
                made += 1
            else:
                failed += 1
                m.write('%s %s %s\n' % (kind, source, obj))
    print('lisahost: %d objects made, %d not (listed in %s; the logs in %s)'
          % (made, failed, missing, os.path.join(work, 'logs')))


def link(lpcc, boot_dir, work, out, args):
    target = objpath(work, out)
    if os.path.exists(target):
        os.remove(target)
    log = 'link-' + out.replace('/', '-') + '.log'
    code = run(tool(lpcc, 'linker', 'lisalinker.py'), ['-o', out.upper()] + args, work, boot_dir, log)
    if code != 0 or not os.path.exists(target):
        with open(os.path.join(work, 'logs', log), errors='replace') as f:
            tail = f.read()[-1500:]
        raise Failed('%s was not linked:\n%s' % (out, tail))
    print('lisahost: %s, %d bytes' % (target, os.path.getsize(target)))


def linklist(path):
    with open(path, 'rb') as f:
        lines = lisatext.from_lisa(f.read())
    names = [line.strip().upper() for line in lines if line.strip().lower().startswith('object/')]
    if not names:
        raise Failed('%s names no objects' % path)
    print(' '.join(names))


USAGE = ('usage: lisahost.py boot OUT DISK... | tree LIST WORK | make LPCC BOOT WORK PLAN MISSING |\n'
         '       link LPCC BOOT WORK OUT [OPTIONS] INPUT... | linklist FILE |\n'
         '       compile|assemble LPCC BOOT WORK SOURCE OBJECT')


def main(argv):
    if sys.version_info < (3, 10):
        print('lisahost: the cross compiler needs Python 3.10 or later (this is %d.%d)' % sys.version_info[:2],
              file=sys.stderr)
        return 2
    try:
        if len(argv) >= 4 and argv[1] == 'boot':
            boot(argv[2], argv[3:])
        elif len(argv) == 4 and argv[1] == 'tree':
            tree(argv[2], argv[3])
        elif len(argv) == 3 and argv[1] == 'linklist':
            linklist(argv[2])
        elif len(argv) == 7 and argv[1] == 'make':
            make(*argv[2:7])
        elif len(argv) >= 7 and argv[1] == 'link':
            link(argv[2], argv[3], argv[4], argv[5], argv[6:])
        elif len(argv) == 7 and argv[1] in ('compile', 'assemble'):
            step = compile_one if argv[1] == 'compile' else assemble_one
            if not step(*argv[2:7]):
                log = os.path.join(argv[4], 'logs', argv[6].replace('/', '-') + '.log')
                with open(log, errors='replace') as f:
                    sys.stderr.write(f.read()[-1500:])
                raise Failed('%s was not made (%s)' % (argv[6], log))
            print('lisahost: %s' % objpath(argv[4], argv[6]))
        else:
            print(USAGE, file=sys.stderr)
            return 2
    except Failed as e:
        print('lisahost: %s' % e, file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
