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
# Lines are compared without trailing spaces; the hash is of the lines joined by a line feed, in the Lisa's
# character set. A rule with no "|" lines deletes. The rules of a file are applied from the bottom up, so each
# rule's line number is that of the unchanged file.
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


class EditError(Exception):
    pass


def digest(lines):
    text = '\n'.join(line.rstrip() for line in lines)
    return hashlib.sha256(text.encode('mac_roman')).hexdigest()[:HASH_DIGITS]


def load(path):
    """{Lisa name: [(line, count, hash, new lines)]} from a rules file."""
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
            elif words[0] == 'at' and len(words) == 4 and name:
                try:
                    current = (int(words[1]), int(words[2]), words[3].lower(), [])
                except ValueError:
                    raise EditError('%s: "at LINE COUNT HASH"' % where)
                if current[0] < 1 or current[1] < 1 or len(current[2]) != HASH_DIGITS:
                    raise EditError('%s: "at LINE COUNT HASH", the hash %d hex digits' % (where, HASH_DIGITS))
                rules[name].append(current)
            else:
                raise EditError('%s: not understood: %s' % (where, raw.strip()))
    return rules


def locate(lines, line, count, want):
    if digest(lines[line - 1:line - 1 + count]) == want:
        return line
    found = [i + 1 for i in range(len(lines) - count + 1) if digest(lines[i:i + count]) == want]
    if len(found) != 1:
        return None
    return found[0]


def apply(name, lines, edits):
    """lines with edits made; EditError if any edit's lines are not found exactly once."""
    lines = list(lines)
    placed = []
    for line, count, want, new in edits:
        at = locate(lines, line, count, want)
        if at is None:
            raise EditError('%s: the %d line(s) for line %d are not in this copy (hash %s)' %
                            (name, count, line, want))
        placed.append((at, count, new))
    placed.sort(reverse=True)
    for (at, count, _), (below, _, _) in zip(placed[1:], placed):
        if at + count > below:
            raise EditError('%s: two rules change line %d' % (name, below))
    for at, count, new in placed:
        lines[at - 1:at - 1 + count] = new
    return lines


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
                for line, count, want, new in edits:
                    print('%s: line %d, %d line(s) -> %d' % (name, line, count, len(new)))
            return 0
    except (EditError, OSError, ValueError) as e:
        print('lisaedit: %s' % e, file=sys.stderr)
        return 1
    sys.stderr.write('usage: lisaedit.py hash FILE LINE COUNT | show RULES\n')
    return 2


if __name__ == '__main__':
    sys.exit(main(sys.argv))
