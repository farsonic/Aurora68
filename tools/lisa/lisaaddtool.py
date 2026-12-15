#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
#
# lisaaddtool.py - puts a Lisa Office System tool (a program built for the Lisa, with its phrase file and its
# icon) on a ProFile image the build has made, and into the desktop's list, so that it shows in the disk's
# window: the image is then ready for the Pi's card as it was before.
#
# Backstory (15 December 2026). The owner asked for a disk for the Pi with a Tetris on it that they had been
# sent and that had been changed here for colour. Neither the image nor the game built can be passed on: the
# image holds Apple's software, and the game is linked with Apple's libraries and is not ours. What can be in
# this repository is the step that puts any such program on an image the owner has built: lisaput.py for the
# files and lisadesk.py for the desktop's list, as build-lisa-os.sh does with Aurora68's own tools in its
# sixth step. A program already on the image (by its tool number) is replaced, so a newer build of it can be
# put on the same way.
#
#   lisaaddtool.py IMAGE --tool N --name NAME --obj FILE [--phrase FILE] [--icon FILE] [--window L,T,R,B]
#                  [--out OUT]
#
# N is the tool's number, the one its program was built for (its phrase file is {TN}PHRASE). NAME is what the
# desktop shows under its icon. The phrase file is the one the phrase compiler made ({TN}PHRASE); the icon is
# one lisaicon.py made ({TN}ICON; the colour desktop of docs/28-lisa.md section 62 draws its coloured inks);
# without one the desktop shows its own. --window is where the tool's window first opens, LEFT,TOP,RIGHT,BOTTOM
# (lisadesk.py). Without --out, IMAGE is changed, and what it was is kept beside it as IMAGE.before-tN (an older
# one of that name is moved to .before-tN.old).
import os
import sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import lisadesk  # noqa: E402
import lisaicon  # noqa: E402
import lisaput  # noqa: E402

USAGE = ('usage: lisaaddtool.py IMAGE --tool N --name NAME --obj FILE [--phrase FILE] [--icon FILE] '
         '[--window L,T,R,B] [--out OUT]\n')


def parse(argv):
    if len(argv) < 2 or argv[1].startswith('--'):
        return None
    opts = {'image': argv[1]}
    rest = argv[2:]
    names = ('--tool', '--name', '--obj', '--phrase', '--icon', '--window', '--out')
    while rest:
        if rest[0] not in names or len(rest) < 2 or rest[0][2:] in opts:
            return None
        opts[rest[0][2:]] = rest[1]
        rest = rest[2:]
    if not all(k in opts for k in ('tool', 'name', 'obj')) or not opts['tool'].isdigit():
        return None
    return opts


def main(argv):
    opts = parse(argv)
    if opts is None:
        sys.stderr.write(USAGE)
        return 2
    number = int(opts['tool'])
    files = [('{T%d}obj' % number, opts['obj'])]
    if 'phrase' in opts:
        files.append(('{T%d}PHRASE' % number, opts['phrase']))
    if 'icon' in opts:
        files.append(('{T%d}ICON' % number, opts['icon']))
    image = opts['image']
    out = opts.get('out', image)
    try:
        window = lisadesk.parse_window(opts['window']) if 'window' in opts else lisaput.WINDOW
        if 'icon' in opts:
            with open(opts['icon'], 'rb') as f:
                try:
                    lisaicon.chars_of(f.read())
                except lisaicon.IconError as e:
                    raise lisaput.PutError('%s is not an icon lisaicon.py made: %s' % (opts['icon'], e)) from None
        vol = lisaput.Volume(image)
        there = {f[0].lower() for f in vol.catalog()}
        for name, path in files:
            with open(path, 'rb') as f:
                data = f.read()
            replaced = name.lower() in there
            if replaced:
                vol.overwrite(name, data)
            else:
                vol.put(name, data)
            print('%-16s %8d bytes%s' % (name, len(data), ' (replaced)' if replaced else ''))
        gone = lisadesk.add_tool(vol, number, opts['name'], window)
        if out == image:
            kept = '%s.before-t%d' % (image, number)
            if os.path.exists(kept):
                os.replace(kept, kept + '.old')
            os.replace(image, kept)
            print('what %s was is kept as %s' % (image, kept))
        vol.save(out)
    except (lisadesk.DeskError, lisaput.PutError, OSError) as e:
        print('lisaaddtool: %s' % e, file=sys.stderr)
        return 1
    print('tool %d is on %s, in the disk\'s window as "%s"%s' % (number, out, opts['name'],
          ' (its older entry replaced)' if gone else ''))
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
