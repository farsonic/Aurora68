#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""aurora68-qemu.py - run an Aurora68 kernel8.img on the development Mac, in QEMU's Raspberry Pi 3 model.

The same kernel the Pi starts, on the solo board (mac.board=solo: no Macintosh, the kernel is the logic
board), as the testbed runs it (tools/run-solo.sh): the 68k machine (the IIci ROM, a declaration ROM and
SCSI disk images) or the Power Macintosh (mac.cpu=ppc: the Beige G3 ROM, an IDE disk image and a CD image).
The disk images, the declaration ROM and the Power Macintosh's settings are the Mac's own files, read and
written in place through QEMU's semihosting (mac.semihost=1); nothing is copied onto a card.

The "Aurora68 Emulator" application (Aurora68Emulator.swift) writes the settings as JSON and starts this
script; it can be run by itself too:

    python3 aurora68-qemu.py --settings settings.json [--resources DIR] [--seconds N] [--display none]

Settings (all optional except the ROM and the disk of the machine chosen):
    machine        "68k" or "ppc"
    kernel         kernel8.img (gzip or plain); default RESOURCES/kernel8.img
    qemu           qemu-system-aarch64; default: Homebrew's, then PATH
    rom68k, declrom, disk68k, disk68k2, ram68k (MB, 0 = the kernel's choice), extra68k
    romPPC, diskPPC, cdPPC, ramPPC (MB, 0 = the kernel's choice), jit (bool), extraPPC
    screen         "WxH": the Pi's HDMI frame buffer, which both machines take as their screen
    zoom, smooth, fullScreen: the Mac's window can be resized, its picture scaled to fit (default on), scaled
                   smoothly (default on, QEMU 9.0 and later), started full screen (default off)
    network        bool: the Mac's Ethernet through tools/pinet.py (a peer at 192.168.68.1 with DHCP)
    fileSharing    bool: TCP to 192.168.68.1 ports 445 (SMB) and 548 (AFP) goes to this Mac's own
                   File Sharing (System Settings, General, Sharing), for Lagoon on the emulated Mac
    remote, remotePort, remoteToken: the kernel's remote control page at http://127.0.0.1:PORT/
    dtb            a bcm2710-rpi-3-b.dtb to use instead of the one fetched (get-firmware.sh's, checked)

Everything this script makes goes in ~/.aurora68-emu: the unpacked kernel, the device tree, links to the
chosen files (the kernel's command line is split at spaces, so paths are given through links without
any), the Power Macintosh's settings file, and the logs (emu68.log, miniuart.log, pinet.log).
"""
import gzip, hashlib, json, os, re, shutil, signal, subprocess, sys, time

RP3_DTB = 'bcm2710-rpi-3-b.dtb'


def say(msg):
    print('[app] ' + msg, flush=True)


def die(msg):
    say(msg)
    sys.exit(2)


def work_dir():
    home = os.path.expanduser('~')
    d = os.path.join(home, '.aurora68-emu')
    if ' ' in d:
        d = '/tmp/aurora68-emu-%d' % os.getuid()
    os.makedirs(os.path.join(d, 'links'), exist_ok=True)
    return d


def find_qemu(setting):
    for c in [setting, '/opt/homebrew/bin/qemu-system-aarch64', '/usr/local/bin/qemu-system-aarch64',
              shutil.which('qemu-system-aarch64') or '']:
        if c and os.path.isfile(c) and os.access(c, os.X_OK):
            return c
    die('qemu-system-aarch64 not found. Install it with Homebrew ("brew install qemu"), or set its path '
        'under Advanced.')


def need_file(path, what):
    if not path:
        die('no %s chosen' % what)
    path = os.path.expanduser(path)
    if not os.path.isfile(path):
        die('%s not found: %s' % (what, path))
    return os.path.abspath(path)


def link(work, name, target):
    """a link without spaces in its path to the user's file, for the kernel's command line"""
    lp = os.path.join(work, 'links', name)
    if os.path.lexists(lp):
        os.remove(lp)
    os.symlink(target, lp)
    if ' ' in lp:
        die('the work folder has a space in its path: %s' % lp)
    return lp


def kernel_image(work, path):
    """kernel8.img as the release ships it is gzip; QEMU is given it plain"""
    out = os.path.join(work, 'kernel.img')
    with open(path, 'rb') as f:
        head = f.read(2)
    if head == b'\x1f\x8b':
        with gzip.open(path, 'rb') as src, open(out, 'wb') as dst:
            shutil.copyfileobj(src, dst)
    else:
        shutil.copyfile(path, out)
    return out


def firmware_source(resources):
    """the device tree's address and checksum, from get-firmware.sh (one place for both)"""
    gf = os.path.join(resources, 'get-firmware.sh') if resources else ''
    if not gf or not os.path.isfile(gf):
        here = os.path.dirname(os.path.abspath(__file__))
        gf = os.path.join(here, '..', 'get-firmware.sh')
    if not os.path.isfile(gf):
        return None, None
    text = open(gf).read()
    m = re.search(r'^FW=(\S+)', text, re.M)
    s = re.search(r'^\. \$FW/' + re.escape(RP3_DTB) + r' ([0-9a-f]{64})', text, re.M)
    return (m.group(1) if m else None), (s.group(1) if s else None)


def device_tree(work, resources, setting):
    if setting:
        return need_file(setting, 'device tree')
    out = os.path.join(work, RP3_DTB)
    url, sha = firmware_source(resources)
    if os.path.isfile(out) and sha and hashlib.sha256(open(out, 'rb').read()).hexdigest() == sha:
        return out
    if not url or not sha:
        die('get-firmware.sh not found: the device tree cannot be fetched (set "dtb" in the settings)')
    say('fetching the Raspberry Pi 3 device tree (%s, Raspberry Pi firmware) once' % RP3_DTB)
    tmp = out + '.part'
    r = subprocess.run(['curl', '-fsSL', '-o', tmp, url + '/' + RP3_DTB])
    if r.returncode != 0 or not os.path.isfile(tmp):
        die('could not fetch the device tree from %s' % url)
    got = hashlib.sha256(open(tmp, 'rb').read()).hexdigest()
    if got != sha:
        os.remove(tmp)
        die('the device tree fetched has the wrong checksum (%s, wanted %s)' % (got, sha))
    os.replace(tmp, out)
    return out


# the first long of a Macintosh ROM is its checksum, the name ROMs go by
KNOWN_ROMS = {0x368CADFE: ('68k', 'Macintosh IIci'), 0x79D68D63: ('ppc', 'Power Macintosh G3 (Beige)'),
              0x78F57389: ('ppc', 'Power Macintosh G3 (Beige, later)'), 0x9FEB69B3: (None, 'Power Macintosh 6100'),
              0xB2E362A8: (None, 'Macintosh SE'), 0x4D1EEEE1: (None, 'Macintosh Plus')}


def check_rom(path, machine):
    size = os.path.getsize(path)
    with open(path, 'rb') as f:
        cks = int.from_bytes(f.read(4), 'big')
    kind, name = KNOWN_ROMS.get(cks, (None, None))
    if machine == '68k':
        if kind == 'ppc' or size == 4 * 1024 * 1024:
            die('%s is a Power Macintosh ROM (%s%08X): choose it on the Power Macintosh side; the 68k machine wants '
                'the Macintosh IIci ROM (368CADFE, 512 KB)' % (os.path.basename(path), (name + ', ') if name else '', cks))
        if size != 512 * 1024 or cks != 0x368CADFE:
            die('%s is not the Macintosh IIci ROM (it is %s, %d KB); the 68k machine wants 368CADFE, 512 KB'
                % (os.path.basename(path), (name + ' ' if name else '') + '%08X' % cks, size // 1024))
    else:
        if size != 4 * 1024 * 1024:
            die('%s is %d KB, not a Power Macintosh G3 ROM (the Beige G3 ROM is 4 MB: 79D68D63 or 78F57389)%s'
                % (os.path.basename(path), size // 1024, ': it is the IIci ROM, for the 68k side' if cks == 0x368CADFE else ''))
        if kind != 'ppc':
            say('note: ROM checksum %08X%s is not one of the Beige G3 ROMs tried (79D68D63, 78F57389)'
                % (cks, ' (' + name + ')' if name else ''))


def qemu_version(qemu):
    try:
        out = subprocess.run([qemu, '--version'], capture_output=True, text=True, timeout=10).stdout
        m = re.search(r'version (\d+)\.(\d+)', out)
        return (int(m.group(1)), int(m.group(2))) if m else (0, 0)
    except (OSError, subprocess.SubprocessError):
        return (0, 0)


def window_options(qemu, display, st):
    """the Mac's window: resizable with the picture scaled to it (zoom-to-fit), smooth scaling, full screen"""
    o = ''
    if st.get('zoom', True):
        o += ',zoom-to-fit=on'
        # cocoa's zoom-interpolation came with QEMU 9.0; an older QEMU refuses an option it does not know
        if display == 'cocoa' and st.get('smooth', True) and qemu_version(qemu) >= (9, 0):
            o += ',zoom-interpolation=on'
    if st.get('fullScreen'):
        o += ',full-screen=on'
    return o


def main():
    args = sys.argv[1:]
    opts = {'--settings': None, '--resources': None, '--seconds': None, '--display': None}
    i = 0
    while i < len(args):
        if args[i] in opts and i + 1 < len(args):
            opts[args[i]] = args[i + 1]
            i += 2
        else:
            die('usage: aurora68-qemu.py --settings FILE [--resources DIR] [--seconds N] [--display none]')
    if not opts['--settings']:
        die('usage: aurora68-qemu.py --settings FILE [--resources DIR] [--seconds N] [--display none]')
    st = json.load(open(opts['--settings']))
    res = opts['--resources'] or os.path.dirname(os.path.abspath(__file__))
    work = work_dir()

    machine = st.get('machine', '68k')
    if machine not in ('68k', 'ppc'):
        die('machine must be "68k" or "ppc"')
    qemu = find_qemu(st.get('qemu', ''))
    kernel = st.get('kernel') or os.path.join(res, 'kernel8.img')
    if not os.path.isfile(os.path.expanduser(kernel)):
        die('no kernel: choose a kernel8.img under Advanced (the one in Aurora68-0.21.zip will do), or build the '
            'application with one inside: tools/macapp/build-app.sh ~/Downloads/Aurora68-0.21.zip')
    kernel = kernel_image(work, need_file(kernel, 'kernel (kernel8.img)'))
    dtb = device_tree(work, res, st.get('dtb', ''))

    screen = st.get('screen', '1024x768')
    m = re.match(r'^(\d+)x(\d+)$', screen)
    if not m:
        die('screen must be WIDTHxHEIGHT, e.g. 1024x768')
    width, height = int(m.group(1)), int(m.group(2))

    tokens = ['enable_cache', 'debug', 'mac.board=solo', 'bt=off', 'wifi=off', 'mac.semihost=1']
    if machine == '68k':
        rom = need_file(st.get('rom68k'), 'Macintosh IIci ROM')
        check_rom(rom, '68k')
        rom = link(work, 'iici.rom', rom)
        decl = st.get('declrom') or os.path.join(res, 'aurora68.declrom')
        tokens.append('mac.declrom=' + link(work, 'aurora68.declrom', need_file(decl, 'declaration ROM')))
        tokens.append('mac.scsi0=' + link(work, 'scsi0.img', need_file(st.get('disk68k'), 'disk image')))
        if st.get('disk68k2'):
            tokens.append('mac.scsi1=' + link(work, 'scsi1.img', need_file(st.get('disk68k2'), 'second disk image')))
        if int(st.get('ram68k', 0) or 0) > 0:
            tokens.append('mac.ram=%d' % int(st['ram68k']))
        extra = st.get('extra68k', '')
    else:
        rom = need_file(st.get('romPPC'), 'Power Macintosh G3 ROM')
        check_rom(rom, 'ppc')
        rom = link(work, 'g3.rom', rom)
        tokens.append('mac.cpu=ppc')
        tokens.append('mac.hd=' + link(work, 'ppc-hd.img', need_file(st.get('diskPPC'), 'disk image')))
        if st.get('cdPPC'):
            tokens.append('mac.cd=' + link(work, 'ppc-cd.iso', need_file(st.get('cdPPC'), 'CD image')))
        nv = os.path.join(work, 'aurorappc-nvram.bin')      # the Macintosh's NVRAM, PRAM and clock, kept between runs
        if not os.path.isfile(nv):
            with open(nv, 'wb') as f:
                f.write(b'\0' * 16384)
        tokens.append('mac.nvram=' + nv)
        if int(st.get('ramPPC', 0) or 0) > 0:
            tokens.append('mac.ram=%d' % int(st['ramPPC']))
        if st.get('jit', True):
            tokens.append('mac.jit=on')
        extra = st.get('extraPPC', '')

    pinet = None
    if st.get('network', True):
        base = os.path.join(work, 'net')
        for ext in ('.tx', '.rx'):
            open(base + ext, 'wb').close()
        tokens.append('mac.net=' + base)
        env = dict(os.environ)
        if st.get('fileSharing', True):
            env['PINET_FORWARD'] = '445=127.0.0.1:445,548=127.0.0.1:548'
        if st.get('remote'):
            port = int(st.get('remotePort', 18068) or 18068)
            token = st.get('remoteToken') or 'aurora68'
            if len(token) < 8 or not re.match(r'^[A-Za-z0-9._-]+$', token):
                die('the remote control token must be at least 8 letters or digits (the kernel refuses a shorter one)')
            tokens += ['remote=on', 'remote.token=' + token]
            env['PINET_KERNEL'] = str(port)
        pn = os.path.join(res, 'pinet.py')
        if not os.path.isfile(pn):
            pn = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'pinet.py')
        if not os.path.isfile(pn):
            die('pinet.py not found (the network helper)')
        pinet = subprocess.Popen([sys.executable, pn, base, 'peer'], env=env,
                                 stdout=open(os.path.join(work, 'pinet.log'), 'w'), stderr=subprocess.STDOUT)
        say('network: the Mac gets 192.168.68.2 by DHCP; 192.168.68.1 is this Mac%s' %
            (' (File Sharing: smb://192.168.68.1 or afp://192.168.68.1 from Lagoon)' if st.get('fileSharing', True) else ''))
        if st.get('remote'):
            say('remote control: http://127.0.0.1:%s/ (token %s) once the kernel has its address' % (env['PINET_KERNEL'], token))
    tokens += extra.split()

    display = opts['--display'] or st.get('display') or ('cocoa' if sys.platform == 'darwin' else 'gtk')
    if display in ('cocoa', 'gtk'):
        display = display + window_options(qemu, display, st)
    mon = os.path.join(work, 'qemu-mon.sock')
    if os.path.exists(mon):
        os.remove(mon)
    cmd = [qemu, '-M', 'raspi3b', '-smp', '4', '-m', '1G', '-name', 'Aurora68 ' + ('68k' if machine == '68k' else 'PowerPC'),
           '-kernel', kernel, '-dtb', dtb, '-initrd', rom, '-append', ' '.join(tokens),
           '-global', 'bcm2835-fb.xres=%d' % width, '-global', 'bcm2835-fb.yres=%d' % height,
           '-device', 'usb-hub,id=h', '-device', 'usb-kbd,bus=usb-bus.0,port=1.1',
           '-device', 'usb-mouse,bus=usb-bus.0,port=1.2',
           '-serial', 'stdio', '-serial', 'file:' + os.path.join(work, 'miniuart.log'),
           '-semihosting-config', 'enable=on,target=native', '-accel', 'tcg,tb-size=256',
           '-monitor', 'unix:%s,server,nowait' % mon, '-display', display]
    say('%s machine, screen %dx%d; kernel command line: %s' % ('68k' if machine == '68k' else 'PowerPC', width, height, ' '.join(tokens)))
    say('click in the QEMU window to give it the mouse; Ctrl-Option-G gives the mouse back')
    log = open(os.path.join(work, 'emu68.log'), 'wb')
    q = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL, cwd=work)

    def stop(signum=None, frame=None):
        for p in (q, pinet):
            if p and p.poll() is None:
                p.terminate()
        for p in (q, pinet):
            if p:
                try:
                    p.wait(5)
                except subprocess.TimeoutExpired:
                    p.kill()

    signal.signal(signal.SIGTERM, lambda s, f: (stop(), sys.exit(0)))
    signal.signal(signal.SIGINT, lambda s, f: (stop(), sys.exit(0)))
    end = time.time() + float(opts['--seconds']) if opts['--seconds'] else None
    if end:
        signal.signal(signal.SIGALRM, lambda s, f: (say('time is up'), stop(), sys.exit(0)))
        signal.alarm(int(float(opts['--seconds'])))
    for line in iter(q.stdout.readline, b''):
        log.write(line)
        log.flush()
        sys.stdout.write(line.decode('utf-8', 'replace'))
        sys.stdout.flush()
    q.wait()
    stop()
    say('QEMU ended (status %d); logs in %s' % (q.returncode, work))
    sys.exit(0 if q.returncode in (0, None) else 1)


if __name__ == '__main__':
    main()
