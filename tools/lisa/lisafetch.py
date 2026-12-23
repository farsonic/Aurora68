#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""lisafetch.py LIST [--roms DIR] [--src DIR] [--workshop DIR] [--office DIR] [--software DIR] [--only KINDS]
             [--known FILE]

Fetches what the one-command build (build-lisa-os.sh) needs and the owner does not have yet, from the places
the owner's own list names, into the four folders the build takes, and the applications the owner wants on
the disk into a fifth.

Backstory (14 December 2026). The owner ran the build's check on a Mac with four empty folders and asked that
the tool fetch what is missing. What is missing is Apple's: the Lisa's ROMs, the Lisa OS source release, the
Lisa Workshop and the Lisa Office System. None of it may be in this repository. The list of addresses was a
file of the owner's, kept beside the owner's Lisa files; since 23 December 2026 the repository has one too,
lisa-sources.txt (the owner: "I don't think apple cares, provided the script is downloading from elsewhere and
we aren't storing it"), and a sources.txt in --home's folder still comes first. This program only reads
the list. What the repository also holds is lisa-known.sha256, the SHA-256 sums of the files
the build was tested with, so that a fetched file can be told from a damaged or a different one.

The list is text, one line for each file to fetch:

    KIND  ADDRESS

KIND is roms, src, workshop, office or software; ADDRESS is an https address with no spaces (%20 for a
space). Lines that are empty or begin with # are skipped. A .zip is opened and the files in it are put in the
folder, each under its own name without the zip's folders; the source release's zip is kept whole (the build
unpacks it). A file that is already in the folder is not fetched again. Names are kept to letters, digits,
dot, dash and underscore, since the build's steps cannot take a space in a disk image's name.

software (the same day, later): the owner pointed at the Internet Archive's collection of Lisa software, one
zip of 415 MB of which the build wants eleven disks of 400 KB, and asked for what makes sense of it on the
disk image. The Archive hands out a single file from inside a zip it keeps: the zip's own address, a slash,
and the file's path in the zip. Such an address is a file's address like any other, and the file is put in
the folder under its own name, so the list names the disks wanted one a line and nothing else is fetched.
What goes on the disk is every application's disk in the folder (tools/lisa/lisa-software.sh); the build
runs without any.

Needs curl. Run by build-lisa-os.sh --fetch LIST for the kinds its check finds missing.
"""
import hashlib
import os
import re
import subprocess
import sys
import urllib.parse
import zipfile

KINDS = ("roms", "src", "workshop", "office", "software")
LARGEST = {"roms": 1 << 20, "workshop": 4 << 20, "office": 4 << 20, "software": 4 << 20, "src": 64 << 20}


def safe_name(name):
    """A file's name without folders, kept to characters every step can take."""
    name = name.replace("\\", "/").split("/")[-1]
    name = re.sub(r"[^A-Za-z0-9._-]+", "_", name).strip("_.")
    return name or "file"


def sha256_of(path):
    digest = hashlib.sha256()
    with open(path, "rb") as f:
        for piece in iter(lambda: f.read(1 << 16), b""):
            digest.update(piece)
    return digest.hexdigest()


def read_known(path):
    """SHA-256 sum -> what the file is, from lisa-known.sha256."""
    known = {}
    if path and os.path.isfile(path):
        with open(path, encoding="utf-8") as f:
            for line in f:
                line = line.strip()
                if line and not line.startswith("#"):
                    parts = line.split(None, 1)
                    if len(parts) == 2 and len(parts[0]) == 64:
                        known[parts[0].lower()] = parts[1]
    return known


def read_list(path):
    entries = []
    with open(path, encoding="utf-8") as f:
        for number, line in enumerate(f, 1):
            line = line.strip()
            if not line or line.startswith("#"):
                continue
            parts = line.split()
            if len(parts) != 2 or parts[0] not in KINDS:
                sys.exit("lisafetch: %s line %d: KIND ADDRESS, where KIND is one of %s"
                         % (path, number, ", ".join(KINDS)))
            if not parts[1].startswith("https://"):
                sys.exit("lisafetch: %s line %d: the address must begin with https://" % (path, number))
            entries.append((parts[0], parts[1]))
    return entries


def say_known(path, known):
    what = known.get(sha256_of(path))
    name = os.path.basename(path)
    if what:
        print("lisafetch:   %s: %s, as the build was tested with" % (name, what))
    elif known:
        print("lisafetch:   %s: not one of the files the build was tested with (the build's check decides)" % name)


def fetch(address, target):
    """The address into target with curl; False when it did not come."""
    part = target + ".part"
    command = ["curl", "-f", "-L", "-s", "-S", "--retry", "3", "--max-time", "600", "-o", part, address]
    try:
        result = subprocess.run(command)
    except FileNotFoundError:
        sys.exit("lisafetch: curl is needed")
    if result.returncode != 0 or not os.path.isfile(part):
        if os.path.isfile(part):
            os.remove(part)
        return False
    os.replace(part, target)
    return True


def unpack(archive, folder, kind, known):
    """The files of a zip into folder, flat; the number put there."""
    count = 0
    with zipfile.ZipFile(archive) as z:
        for info in z.infolist():
            name = info.filename
            if name.endswith("/") or "__MACOSX" in name or os.path.basename(name).startswith("."):
                continue
            if info.file_size > LARGEST[kind]:
                print("lisafetch:   %s in the zip is too large to be one of the build's files: left out" % name)
                continue
            target = os.path.join(folder, safe_name(name))
            if not os.path.exists(target):
                with z.open(info) as source, open(target, "wb") as out:
                    out.write(source.read(LARGEST[kind] + 1))
                count += 1
                say_known(target, known)
    return count


def main():
    arguments = sys.argv[1:]
    if not arguments or arguments[0] in ("-h", "--help"):
        print(__doc__)
        return 0 if arguments else 2
    listing = arguments[0]
    folders = {}
    only = set(KINDS)
    known_path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "lisa-known.sha256")
    i = 1
    while i < len(arguments):
        option = arguments[i]
        if option in ("--roms", "--src", "--workshop", "--office", "--software", "--only",
                      "--known") and i + 1 < len(arguments):
            value = arguments[i + 1]
            if option == "--only":
                only = set(word for word in value.replace(",", " ").split() if word in KINDS)
            elif option == "--known":
                known_path = value
            else:
                folders[option[2:]] = value
            i += 2
        else:
            sys.exit("lisafetch: unknown argument %s" % option)
    if not os.path.isfile(listing):
        sys.exit("lisafetch: the list %s is not there" % listing)
    known = read_known(known_path)
    failed = 0
    fetched = 0
    for kind, address in read_list(listing):
        if kind not in only or kind not in folders:
            continue
        folder = folders[kind]
        os.makedirs(folder, exist_ok=True)
        name = safe_name(urllib.parse.unquote(urllib.parse.urlsplit(address).path))
        target = os.path.join(folder, name)
        is_zip = name.lower().endswith(".zip")
        marker = os.path.join(folder, "." + name + ".fetched")
        if os.path.exists(target) or (is_zip and os.path.exists(marker)):
            continue
        print("lisafetch: %s: fetching %s" % (kind, name))
        if not fetch(address, target):
            print("lisafetch:   it did not come from %s" % urllib.parse.urlsplit(address).netloc)
            failed += 1
            continue
        fetched += 1
        if os.path.getsize(target) > LARGEST[kind] * (1 if not is_zip else 16):
            print("lisafetch:   %s is too large to be what the build needs: left where it is, unopened" % name)
            continue
        if is_zip and kind != "src":
            try:
                count = unpack(target, folder, kind, known)
            except zipfile.BadZipFile:
                print("lisafetch:   %s is not a zip file after all" % name)
                failed += 1
                continue
            os.remove(target)
            with open(marker, "w", encoding="utf-8") as f:
                f.write("%d files from this zip were put here\n" % count)
        else:
            say_known(target, known)
    if fetched or failed:
        print("lisafetch: %d fetched, %d did not come" % (fetched, failed))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
