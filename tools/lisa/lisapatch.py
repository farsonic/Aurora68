#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
#
# lisapatch.py - Aurora68's changes to Apple's Lisa OS source as patches that anyone who has the source release
# can apply, with this script or with ed, patch or ex (tools/lisa/patches/README.md, docs/30-lisa-patches.md).
#
# Backstory (14 December 2026). The changes had been edit rules from the first (tools/lisa/edits,
# tools/lisa/lisaedit.py), read only by Aurora68's own build. The owner asked that they be "xdelta or diff
# patches that anyone can use for builds", with our build still using them. A patch in the usual form, diff -u,
# cannot be published: it holds the lines it takes out and the lines around them, and those are Apple's, which
# the release's licence does not let anyone pass on. A binary delta of the built system would hold Apple's code
# compiled. What can be published is the kind of diff that holds only the new lines, diff -e, an ed script; a
# rule is one of those with a hash in front. So: the rules stay what is written by hand, each file of them is
# also kept as ed scripts (tools/lisa/patches/NAME, one script for each source file, and FILES with the SHA-256
# of the file each is for), the build changes the source by running the same scripts (lisaedit.apply), and
# `check` stops if the two ever differ. For whoever wants an ordinary patch, `diff` makes one from the owner's
# own copy of the release, on the owner's computer, where it must stay.
#
#   lisapatch.py list
#       the patches, the files each changes and how many changes
#   lisapatch.py apply TOP OUT PATCH... [--years YYYY] [--osversion A.B.C] [--set WORD=VALUE]...
#       TOP is the release (the folder holding LISA_OS). The files the patches change are written, changed, under
#       OUT with the release's own folders and names, to be copied over a copy of the release or read. A PATCH is
#       a name from `list` or a file of rules. Several patches for one file are made together, each from the
#       unchanged file's line numbers; every change is checked against the hash of the lines it replaces
#   lisapatch.py diff TOP PATCH... [the same options]
#       the same changes as one diff -u on standard output, for patch -p1 in a copy of the release. It holds
#       Apple's lines: for the owner's own use, not to be passed on
#   lisapatch.py ed OUT PATCH... [the same options] [--src TOP]
#       one ed script for each file, the patches merged, as OUT/NAME.ed: what to give ed or patch -e when more
#       than one patch changes a file (a script alone is for the unchanged file). With --src the lines are
#       checked against the release first
#   lisapatch.py export [--src TOP]
#       writes tools/lisa/patches from tools/lisa/edits; with --src also each FILES (the release's path of each
#       file, its lines and its SHA-256)
#   lisapatch.py check [--src TOP]
#       the scripts in tools/lisa/patches are the rules' own. With --src: each file of the release has the
#       SHA-256 recorded; each script, run on the release's file, gives byte for byte what the rules give the
#       build; the same again through ex or ed where one is installed, and the diff -u through patch
#
# Three patches have words between @ signs that a build fills in (years-from, clock-from, osversion): --years
# and --osversion fill them as tools/lisa/lisa-osbuild.sh and lisa-clock.sh do, --set fills any one.
import hashlib
import os
import re
import shutil
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import lisaedit  # noqa: E402
import lisasrc  # noqa: E402
import lisatext  # noqa: E402

EDITS = os.path.join(HERE, 'edits')
PATCHES = os.path.join(HERE, 'patches')
WORD = re.compile(r'@([A-Z][A-Z0-9]*)@')
SAMPLE = {'years': 2037, 'osversion': '13.4.0'}     # what `check` fills the words with


class PatchError(Exception):
    pass


def words_for(years=None, osversion=None, more=()):
    """The words a build fills in, as lisa-osbuild.sh and lisa-clock.sh reckon them."""
    words = {}
    if years is not None:
        if not 2022 <= years <= 2049:
            raise PatchError('--years is the first of sixteen years, 2022 to 2049')
        first2, last2 = years % 100, (years + 15) % 100
        words.update(FIRST=years, LAST=years + 15, ADD=(16 - (years - 1980) % 16) % 16, OLDFIRST=years - 100,
                     OLDLAST=years - 85, F2=first2, L2=last2, T1=first2 // 10, T2=last2 // 10)
    if osversion is not None:
        if not re.fullmatch(r'[1-9][0-9]{0,2}\.[0-9]\.[0-9]', osversion):
            raise PatchError('--osversion is A.B.C: A from 1 to 327, B and C one digit each')
        a, b, c = (int(part) for part in osversion.split('.'))
        if a * 100 + b * 10 + c > 32767:
            raise PatchError('--osversion %s: the number is kept in 16 bits, so A is 327 at most' % osversion)
        words.update(NUMBER=a * 100 + b * 10 + c, TEXT=osversion)
    for item in more:
        word, eq, value = item.partition('=')
        if not eq or not re.fullmatch(r'[A-Z][A-Z0-9]*', word):
            raise PatchError('--set WORD=VALUE')
        words[word] = value
    return {word: str(value) for word, value in words.items()}


def fill(text, words):
    return WORD.sub(lambda m: words.get(m.group(1), m.group(0)), text)


def rules_path(patch):
    if os.path.sep in patch or patch.endswith('.edits'):
        return patch
    path = os.path.join(EDITS, patch + '.edits')
    if not os.path.exists(path):
        raise PatchError('no patch named %s (lisapatch.py list)' % patch)
    return path


def load(patch, words=None, need_words=True):
    """{Lisa name: rules} of a patch, its words filled in."""
    path = rules_path(patch)
    with open(path, encoding='utf-8') as f:
        text = fill(f.read(), words or {})
    left = sorted(set(m for line in text.splitlines() if not line.lstrip().startswith('#')
                      for m in WORD.findall(line)))
    if left and need_words:
        raise PatchError('%s has words to fill in (%s): give --years, --osversion or --set' %
                         (patch, ', '.join(left)))
    with tempfile.NamedTemporaryFile('w', suffix='.edits', encoding='utf-8', delete=False) as f:
        f.write(text)
    try:
        return lisaedit.load(f.name)
    except lisaedit.EditError as e:
        raise PatchError(str(e).replace(f.name, path))
    finally:
        os.unlink(f.name)


def merged(patches, words):
    rules = {}
    for patch in patches:
        for name, edits in load(patch, words).items():
            rules.setdefault(name, []).extend(edits)
    return rules


def as_written(edits):
    """The rules' lines where the rules say they are, with no release to look in."""
    return [(line, count, new, how) for line, count, _, new, how in edits]


def script_name(name):
    return name.replace('/', '-') + '.ed'


def release_map(top):
    """{Lisa name: path under top} in the order the builds look: the OS's folders, the libraries, the programs."""
    dirs = [os.path.join(top, 'LISA_OS', d) for d in ('BUILD', 'OS exec files', 'OS')]
    for group in (os.path.join(top, 'LISA_OS', 'LIBS'), os.path.join(top, 'APPS')):
        if os.path.isdir(group):
            dirs.extend(os.path.join(group, d) for d in sorted(os.listdir(group)))
    dirs = [d for d in dirs if os.path.isdir(d)]
    if not dirs:
        raise PatchError('%s is not the release: no LISA_OS folder with OS in it' % top)
    return dict((name, os.path.relpath(path, top)) for name, path in lisasrc.release_files(dirs))


def raw_lines(path):
    """The file's lines as bytes, and whether its last line ends with a line feed."""
    with open(path, 'rb') as f:
        data = f.read()
    if b'\r' in data:
        raise PatchError('%s has carriage returns: the scripts are for the release\'s .unix.txt files' % path)
    lines = data.split(b'\n')
    closed = lines[-1] == b''
    if closed:
        lines.pop()
    return lines, closed


def raw_bytes(lines, closed):
    return b'\n'.join(lines) + (b'\n' if closed else b'')


def changed(top, where, name, edits):
    """(the release's bytes, the changed bytes) of one file, its rules found by their hashes."""
    if name not in where:
        raise PatchError('the release has no file for %s' % name)
    lines, closed = raw_lines(os.path.join(top, where[name]))
    text = [line.decode('mac_roman') for line in lines]
    script = lisaedit.ed_script(lisaedit.place(name, text, edits))
    after = lisaedit.run_ed(text, lisaedit.parse_ed(script, name), name)
    return raw_bytes(lines, closed), raw_bytes([line.encode('mac_roman') for line in after], closed)


def patch_names():
    return sorted(f[:-len('.edits')] for f in os.listdir(EDITS) if f.endswith('.edits'))


def exported(patch):
    """{script name: text} of a patch as tools/lisa/patches holds it: from the rules as written."""
    return dict((script_name(name), lisaedit.ed_script(as_written(edits)))
                for name, edits in load(patch, need_words=False).items())


def cmd_list():
    for patch in patch_names():
        rules = load(patch, need_words=False)
        print('%-12s %2d changes in %s' % (patch, sum(len(edits) for edits in rules.values()),
                                           ', '.join(sorted(rules))))
    return 0


def cmd_apply(top, out, patches, words):
    where = release_map(top)
    for name, edits in sorted(merged(patches, words).items()):
        _, after = changed(top, where, name, edits)
        target = os.path.join(out, where[name])
        os.makedirs(os.path.dirname(target), exist_ok=True)
        with open(target, 'wb') as f:
            f.write(after)
        print('%s: %d changes' % (target, len(edits)))
    return 0


def unified(top, where, rules, work):
    """One diff -u of every changed file, as bytes; work is a folder for the changed copies."""
    out = b''
    for number, (name, edits) in enumerate(sorted(rules.items())):
        _, after = changed(top, where, name, edits)
        copy = os.path.join(work, '%d' % number)
        with open(copy, 'wb') as f:
            f.write(after)
        rel = where[name].replace(os.path.sep, '/')
        run = subprocess.run(['diff', '-a', '-u', '--label', 'a/' + rel, '--label', 'b/' + rel,
                              os.path.join(top, where[name]), copy], stdout=subprocess.PIPE)
        if run.returncode not in (0, 1):
            raise PatchError('diff failed on %s' % name)
        out += run.stdout
    return out


def cmd_diff(top, patches, words):
    if not shutil.which('diff'):
        raise PatchError('this needs the diff command')
    with tempfile.TemporaryDirectory() as work:
        sys.stdout.buffer.write(unified(top, release_map(top), merged(patches, words), work))
    sys.stderr.write('lisapatch: this diff holds lines of Apple\'s source: it is for your own use, not to pass on\n')
    return 0


def cmd_ed(out, patches, words, top):
    rules = merged(patches, words)
    where = release_map(top) if top else None
    os.makedirs(out, exist_ok=True)
    for name, edits in sorted(rules.items()):
        if where:
            if name not in where:
                raise PatchError('the release has no file for %s' % name)
            lines, _ = raw_lines(os.path.join(top, where[name]))
            placed = lisaedit.place(name, [line.decode('mac_roman') for line in lines], edits)
        else:
            placed = sorted(as_written(edits), key=lambda rule: rule[0], reverse=True)
            for (at, count, _, _), (below, _, _, _) in zip(placed[1:], placed):
                if at + count > below:
                    raise PatchError('%s: two rules name line %d' % (name, below))
        with open(os.path.join(out, script_name(name)), 'w', encoding='mac_roman', newline='\n') as f:
            f.write(lisaedit.ed_script(placed))
        print('%s: %d changes' % (os.path.join(out, script_name(name)), len(edits)))
    return 0


def manifest(patch):
    path = os.path.join(PATCHES, patch, 'FILES')
    rows = {}
    if os.path.exists(path):
        with open(path, encoding='utf-8') as f:
            for line in f.read().splitlines():
                if line and not line.startswith('#'):
                    script, rel, count, digest = line.split('\t')
                    rows[script] = (rel, int(count), digest)
    return rows


def cmd_export(top):
    where = release_map(top) if top else None
    for patch in patch_names():
        folder = os.path.join(PATCHES, patch)
        os.makedirs(folder, exist_ok=True)
        scripts = exported(patch)
        for old in os.listdir(folder):
            if old.endswith('.ed') and old not in scripts:
                os.unlink(os.path.join(folder, old))
        for script, text in scripts.items():
            with open(os.path.join(folder, script), 'w', encoding='mac_roman', newline='\n') as f:
                f.write(text)
        if where:
            with open(os.path.join(folder, 'FILES'), 'w', encoding='utf-8', newline='\n') as f:
                f.write('# script, the file of Apple\'s release it changes, that file\'s lines and its SHA-256\n')
                for name in sorted(load(patch, need_words=False)):
                    if name not in where:
                        raise PatchError('%s: the release has no file for %s' % (patch, name))
                    lines, _ = raw_lines(os.path.join(top, where[name]))
                    with open(os.path.join(top, where[name]), 'rb') as g:
                        digest = hashlib.sha256(g.read()).hexdigest()
                    f.write('%s\t%s\t%d\t%s\n' % (script_name(name), where[name].replace(os.path.sep, '/'),
                                                 len(lines), digest))
        print('%s: %d scripts' % (folder, len(scripts)))
    return 0


def through_editor(editor, original, script, work):
    """original changed by an ed script through ex or ed itself; the bytes that come out."""
    copy = os.path.join(work, 'copy')
    with open(copy, 'wb') as f:
        f.write(original)
    if editor == 'ed':
        command = ['ed', '-s', copy]
    else:
        command = ['ex', '-u', 'NONE', '-i', 'NONE', '-b', '-n', '-s', '--cmd', 'set enc=latin1', copy]
    env = dict(os.environ, LC_ALL='C')
    run = subprocess.run(command, input=script.encode('mac_roman') + b'w\nq\n', env=env,
                         stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if run.returncode != 0:
        raise PatchError('%s failed: %s' % (editor, run.stderr.decode('latin-1').strip()))
    with open(copy, 'rb') as f:
        return f.read()


def cmd_check(top):
    bad = 0
    names = patch_names()
    for patch in names:
        folder = os.path.join(PATCHES, patch)
        want = exported(patch)
        have = sorted(f for f in os.listdir(folder) if f.endswith('.ed')) if os.path.isdir(folder) else []
        rows = manifest(patch)
        if have != sorted(want) or sorted(rows) != sorted(want):
            print('%s: the scripts or FILES are not the rules\' files (lisapatch.py export --src TOP)' % patch)
            bad += 1
            continue
        for script, text in want.items():
            with open(os.path.join(folder, script), encoding='mac_roman', newline='') as f:
                if f.read() != text:
                    print('%s/%s is not what the rules give (lisapatch.py export)' % (patch, script))
                    bad += 1
    print('lisapatch: %d patches, %s' % (len(names), 'each script the rules\' own' if not bad else
                                         '%d not in step' % bad))
    if bad or not top:
        return 1 if bad else 0
    where = release_map(top)
    words = words_for(SAMPLE['years'], SAMPLE['osversion'])
    editors = [e for e in ('ed', 'ex') if shutil.which(e)]
    tools = shutil.which('diff') and shutil.which('patch')
    files = 0
    with tempfile.TemporaryDirectory() as work:
        for patch in names:
            rows = manifest(patch)
            rules = load(patch, words)
            for name, edits in sorted(rules.items()):
                script = script_name(name)
                rel, count, digest = rows[script]
                original, after = changed(top, where, name, edits)
                if hashlib.sha256(original).hexdigest() != digest:
                    print('%s/%s: the release\'s file is not the one recorded in FILES' % (patch, script))
                    bad += 1
                    continue
                with open(os.path.join(PATCHES, patch, script), encoding='mac_roman', newline='') as f:
                    published = fill(f.read(), words)
                lines, closed = raw_lines(os.path.join(top, where[name]))
                if len(lines) != count:
                    print('%s/%s: FILES has the wrong number of lines' % (patch, script))
                    bad += 1
                mine = [line.encode('mac_roman') for line in lisaedit.run_ed(
                    [line.decode('mac_roman') for line in lines], lisaedit.parse_ed(published, script), script)]
                if raw_bytes(mine, closed) != after:
                    print('%s/%s: the script does not give what the rules give' % (patch, script))
                    bad += 1
                # what the build feeds the Workshop is the same lines (lisasrc.prepare, lisaedit.apply)
                built = lisaedit.apply(name, lisaedit.release_lines(os.path.join(top, where[name])), edits)
                ending = after[:-1] if after.endswith(b'\xff') else after
                if built != lisatext.host_lines(ending.decode('mac_roman')):
                    print('%s/%s: the build\'s lines differ' % (patch, script))
                    bad += 1
                for editor in editors:
                    if through_editor(editor, original, published, work) != after:
                        print('%s/%s: %s gives another file' % (patch, script, editor))
                        bad += 1
                files += 1
            if tools:
                tree = os.path.join(work, 'tree-' + patch)
                for name in rules:
                    target = os.path.join(tree, where[name])
                    os.makedirs(os.path.dirname(target), exist_ok=True)
                    shutil.copyfile(os.path.join(top, where[name]), target)
                run = subprocess.run(['patch', '-s', '-p1', '-d', tree], input=unified(top, where, rules, work),
                                     stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
                for name, edits in rules.items():
                    with open(os.path.join(tree, where[name]), 'rb') as f:
                        if run.returncode != 0 or f.read() != changed(top, where, name, edits)[1]:
                            print('%s: patch -p1 of the diff -u does not give %s' % (patch, name))
                            bad += 1
    print('lisapatch: %d scripts run on the release: %s; also through %s; the diff -u through patch: %s' %
          (files, 'each gives what the build gets' if not bad else '%d faults' % bad,
           ' and '.join(editors) if editors else 'neither ed nor ex (not installed)',
           'tried' if tools else 'not tried (no diff or patch)'))
    return 1 if bad else 0


def main(argv):
    args, options = [], {'set': []}
    rest = argv[1:]
    while rest:
        arg = rest.pop(0)
        if arg in ('--years', '--osversion', '--set', '--src') and rest:
            if arg == '--set':
                options['set'].append(rest.pop(0))
            else:
                options[arg[2:]] = rest.pop(0)
        else:
            args.append(arg)
    try:
        years = int(options['years']) if 'years' in options else None
        words = words_for(years, options.get('osversion'), options['set'])
        top = options.get('src')
        if args == ['list']:
            return cmd_list()
        if len(args) >= 4 and args[0] == 'apply':
            return cmd_apply(args[1], args[2], args[3:], words)
        if len(args) >= 3 and args[0] == 'diff':
            return cmd_diff(args[1], args[2:], words)
        if len(args) >= 3 and args[0] == 'ed':
            return cmd_ed(args[1], args[2:], words, top)
        if args == ['export']:
            return cmd_export(top)
        if args == ['check']:
            return cmd_check(top)
    except (PatchError, lisaedit.EditError, OSError, ValueError) as e:
        print('lisapatch: %s' % e, file=sys.stderr)
        return 1
    sys.stderr.write('usage: lisapatch.py list | apply TOP OUT PATCH... | diff TOP PATCH... | ed OUT PATCH... '
                     '[--src TOP] | export [--src TOP] | check [--src TOP]   [--years YYYY] [--osversion A.B.C] '
                     '[--set WORD=VALUE]...\n')
    return 2


if __name__ == '__main__':
    sys.exit(main(sys.argv))
