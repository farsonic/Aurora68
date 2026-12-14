#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
#
# lisaedit.py - our changes to the Lisa OS source, kept as edit rules that hold none of Apple's text, for the
# one-command build (docs/29-lisa-source.md, sections 3 and 4).
#
# Backstory (14 December 2026). Written when the kernel first built and booted from the source release, so that
# Lisa OS could be changed (real years first) without the repository holding any of the release: Apple's licence
# does not allow it to be passed on. A rule names a file by its Lisa name, a line, how many lines it replaces and
# the start of the SHA-256 of those lines; the new lines that follow are ours. The rules are applied to the
# owner's copy as it is prepared for the Workshop (lisasrc.py prepare --edits). If the lines are not where the
# rule says, they are looked for anywhere in the file by their hash; a rule that finds them nowhere, or in more
# than one place, stops the build, so nothing is changed by guesswork.
#
# A rules file:
#
#   # a comment
#   file SOURCE/CLOCK.TEXT
#   at 197 1 3f2a9c0e41d7b5a2       the line(s) at 197, 1 of them, with this hash...
#   | our first new line            ...become these lines (the text after "| ")
#   | our second new line
#
#   before 416 1 0123456789abcdef   the line(s) at 416 stay as they are, and these lines go in above them
#   | ours
#   after 333 1 fedcba9876543210    the same, with the new lines below them
#   | ours
#
# Lines are compared without trailing spaces; the hash is of the lines joined by a line feed, in the Lisa's
# character set. A rule with no "|" lines deletes. The rules of a file are applied from the bottom up, so each
# rule's line number is that of the unchanged file. "before" and "after" came later the same day, with the rules
# for more memory: adding lines beside one of Apple's by "at" meant writing Apple's line out again among ours,
# and the rules are to hold none of them. Thirteen such lines had got into the 68020's rules that way; they were
# reshaped, and a rule whose new line is, spaces and case aside, a line of the file it changes now stops the
# build like any other bad rule (lines of ten characters or fewer, an "end;" or a "rts", are let be).
#
# Later that day the owner asked that the changes be "xdelta or diff patches that anyone can use for builds",
# and that the build go on using them. A diff as diff -u writes it holds the lines it replaces and the lines
# around them, which are Apple's and may not be passed on. The one diff format that holds only what is new is the
# oldest, the ed script (diff -e): "39c", the new lines, a line with a full stop. A rule is that with a hash in
# front, so the rules are now turned into an ed script and the script is what changes the file (ed_script,
# run_ed), here as in ed, in patch -e and in ex. tools/lisa/lisapatch.py writes the scripts out
# (tools/lisa/patches), applies them for anyone who has the release, and makes an ordinary diff -u on the
# owner's own computer for whoever wants to read one.
#
#   lisaedit.py hash FILE LINE COUNT      the hash to write in a rule (FILE: a release file, .unix.txt)
#   lisaedit.py show RULES                the rules, file by file
import hashlib
import os
import sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import lisatext  # noqa: E402

HASH_DIGITS = 16
OWN_LINE_FLOOR = 10     # a new line longer than this, spaces aside, may not be one of the file's own


class EditError(Exception):
    pass


def digest(lines):
    text = '\n'.join(line.rstrip() for line in lines)
    return hashlib.sha256(text.encode('mac_roman')).hexdigest()[:HASH_DIGITS]


def load(path):
    """{Lisa name: [(line, count, hash, new lines, 'at'|'before'|'after')]} from a rules file."""
    rules, name, current = {}, None, None
    with open(path, encoding='utf-8') as f:
        for number, raw in enumerate(f.read().splitlines(), 1):
            where = '%s:%d' % (path, number)
            if raw.startswith('|'):
                if current is None:
                    raise EditError('%s: new lines before any "at"' % where)
                current[3].append(raw[2:] if raw.startswith('| ') else raw[1:])
                continue
            words = raw.split('#', 1)[0].split()
            if not words:
                continue
            if words[0] == 'file' and len(words) == 2:
                name = words[1].upper()
                rules.setdefault(name, [])
                current = None
            elif words[0] in ('at', 'before', 'after') and len(words) == 4 and name:
                try:
                    current = (int(words[1]), int(words[2]), words[3].lower(), [], words[0])
                except ValueError:
                    raise EditError('%s: "%s LINE COUNT HASH"' % (where, words[0]))
                if current[0] < 1 or current[1] < 1 or len(current[2]) != HASH_DIGITS:
                    raise EditError('%s: "%s LINE COUNT HASH", the hash %d hex digits' %
                                    (where, words[0], HASH_DIGITS))
                rules[name].append(current)
            else:
                raise EditError('%s: not understood: %s' % (where, raw.strip()))
    return rules


def squeezed(line):
    return ''.join(line.split()).lower()


def locate(lines, line, count, want):
    if digest(lines[line - 1:line - 1 + count]) == want:
        return line
    found = [i + 1 for i in range(len(lines) - count + 1) if digest(lines[i:i + count]) == want]
    if len(found) != 1:
        return None
    return found[0]


def ed_script(placed):
    """The ed script (as diff -e writes one) for rules whose lines are known: [(line, count, new lines, how)].
    Its commands run from the bottom of the file up, so every line number is the unchanged file's."""
    out = []
    for at, count, new, how in sorted(placed, key=lambda rule: rule[0], reverse=True):
        for text in new:
            if text == '.' or '\n' in text or '\r' in text:
                raise EditError('a new line that is a full stop alone, or holds a line end, cannot go into an ed '
                                'script (line %d)' % at)
        if how == 'before':
            address, command = '%d' % (at - 1), 'a'
        elif how == 'after':
            address, command = '%d' % (at + count - 1), 'a'
        else:
            address = '%d' % at if count == 1 else '%d,%d' % (at, at + count - 1)
            command = 'c' if new else 'd'
        if command == 'a' and not new:
            continue
        out.append(address + command)
        if command != 'd':
            out.extend(new)
            out.append('.')
    return ''.join(line + '\n' for line in out)


def parse_ed(text, where='ed script'):
    """[(first, last, 'a'|'c'|'d'|'i', lines)] from an ed script of the kind diff -e writes (and ed_script):
    addresses are numbers, the commands a, c, d and i; a closing w or q is let be."""
    commands, lines, i = [], text.split('\n'), 0
    if lines and lines[-1] == '':
        lines.pop()
    while i < len(lines):
        line = lines[i]
        i += 1
        if line in ('w', 'q', 'wq'):
            continue
        head, command = line[:-1], line[-1:]
        first, _, last = head.partition(',')
        if command not in ('a', 'c', 'd', 'i') or not first.isdigit() or (last and not last.isdigit()):
            raise EditError('%s: not a command of a diff -e script: %s' % (where, line))
        first, last = int(first), int(last or first)
        body = []
        if command != 'd':
            while True:
                if i >= len(lines):
                    raise EditError('%s: the text after "%s" has no closing full stop' % (where, line))
                if lines[i] == '.':
                    i += 1
                    break
                body.append(lines[i])
                i += 1
        commands.append((first, last, command, body))
    return commands


def run_ed(lines, commands, where='ed script'):
    """lines after the commands, each taken as ed takes it: against the lines as they then are."""
    lines = list(lines)
    for first, last, command, body in commands:
        low = 0 if command == 'a' else 1
        if not low <= first <= last <= len(lines):
            raise EditError('%s: no line %d,%d in a file of %d lines' % (where, first, last, len(lines)))
        if command == 'a':
            lines[last:last] = body
        elif command == 'i':
            lines[first - 1:first - 1] = body
        else:
            lines[first - 1:last] = body
    return lines


def place(name, lines, edits):
    """[(line, count, new lines, how)] for edits, each found in lines by its hash; EditError if any edit's lines
    are not found exactly once, two edits name the same line, or a new line is one of the file's own."""
    theirs = set(squeezed(line) for line in lines)
    placed = []
    for line, count, want, new, how in edits:
        for text in new:
            if len(squeezed(text)) > OWN_LINE_FLOOR and squeezed(text) in theirs:
                raise EditError('%s: the rule for line %d repeats a line of the file: use "before" or "after", '
                                'or write it anew' % (name, line))
        at = locate(lines, line, count, want)
        if at is None:
            raise EditError('%s: the %d line(s) for line %d are not in this copy (hash %s)' %
                            (name, count, line, want))
        placed.append((at, count, new, how))
    placed.sort(key=lambda rule: rule[0], reverse=True)
    for (at, count, _, _), (below, _, _, _) in zip(placed[1:], placed):
        if at + count > below:
            raise EditError('%s: two rules name line %d' % (name, below))
    return placed


def apply(name, lines, edits):
    """lines with edits made: the edits are found (place), written as an ed script and the script is run."""
    lines = list(lines)
    return run_ed(lines, parse_ed(ed_script(place(name, lines, edits)), name), name)


def release_lines(path):
    with open(path, 'rb') as f:
        data = f.read()
    if data.endswith(b'\xff'):
        data = data[:-1]
    return lisatext.host_lines(data.decode('mac_roman'))


def main(argv):
    try:
        if len(argv) == 5 and argv[1] == 'hash':
            lines = release_lines(argv[2])
            line, count = int(argv[3]), int(argv[4])
            print(digest(lines[line - 1:line - 1 + count]))
            return 0
        if len(argv) == 3 and argv[1] == 'show':
            for name, edits in sorted(load(argv[2]).items()):
                for line, count, want, new, how in edits:
                    if how == 'at':
                        print('%s: line %d, %d line(s) -> %d' % (name, line, count, len(new)))
                    else:
                        print('%s: %d line(s) %s line %d' % (name, len(new), how, line))
            return 0
    except (EditError, OSError, ValueError) as e:
        print('lisaedit: %s' % e, file=sys.stderr)
        return 1
    sys.stderr.write('usage: lisaedit.py hash FILE LINE COUNT | show RULES\n')
    return 2


if __name__ == '__main__':
    sys.exit(main(sys.argv))
