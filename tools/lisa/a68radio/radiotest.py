#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
#
# radiotest.py - a radio station on the PC for testing Aurora68 Radio (a68radio.pas) in lisarun, over the network
# of docs/28 section 33 (lisanet.py): an MP3 file played out as Shoutcast and Icecast servers do, with the answers
# a station may give besides.
#
# Backstory (28 December 2026). Written for the Lisa's port of Aurora68 Play's internet radio, so that everything
# the tool does with an answer can be tried without the internet: the stream with ICY metadata (titles in UTF-8,
# one with an apostrophe in it), Shoutcast 1's "ICY 200 OK" with no content type and a Latin-1 title, a
# redirection, three that go round in a circle, one to https, a playlist (.pls), a page that is not audio, a
# missing station, and a stream that is cut off after 40 KB once and plays on when asked again. Each connection's
# audio, as sent and without the metadata, goes to LOG.N (N from 1), so that a test can compare it with what the
# Lisa gave its sound card (lisarun --sound-dump); requests go to LOG.
#
#   radiotest.py MP3 ADDRESS PORT LOG [--rate BYTES]    plays MP3 again and again, BYTES a second (16000:
#                                                     128 kbit/s); until stopped
#
# The station list for the test (mkstations.py make OUT --from FILE) names these paths; radiotest.py list ADDRESS
# PORT writes it.
import socketserver
import sys
import threading
import time

METAINT = 8192
TITLES = ['Aurora68 Test Radio \u2014 Caf\u00e9 Ol\u00e9', "The Testers - Don't Stop", 'Third Song in the Hour']
LATIN1 = 'Gr\u00fc\u00dfe aus M\u00fcnchen'

state = {'conn': 0, 'drops': 0}
lock = threading.Lock()


def meta(title, encoding):
    text = ("StreamTitle='%s';StreamUrl='';" % title).encode(encoding)
    n = (len(text) + 15) // 16
    return bytes([n]) + text + b'\0' * (16 * n - len(text))


class Station(socketserver.BaseRequestHandler):
    def handle(self):
        f = self.request.makefile('rb')
        lines = []
        while True:
            line = f.readline(1024)
            if not line or line in (b'\r\n', b'\n'):
                break
            lines.append(line.decode('latin-1').rstrip('\r\n'))
        if not lines:
            return
        with lock:
            state['conn'] += 1
            n = state['conn']
            with open(self.server.log, 'a') as log:
                log.write('%d %s\n' % (n, ' | '.join(lines)))
        path = lines[0].split(' ')[1] if ' ' in lines[0] else '/'
        here = 'http://%s:%d' % self.server.server_address
        send = self.request.sendall
        if path == '/stream':
            self.stream(n, b'HTTP/1.0 200 OK\r\nContent-Type: audio/mpeg\r\nicy-name: Aurora68 Test Radio\r\n'
                        b'icy-br: 128\r\nicy-metaint: %d\r\n\r\n' % METAINT, TITLES, 'utf-8', None)
        elif path == '/icy':
            self.stream(n, b'ICY 200 OK\r\nicy-name: Shoutcast One\r\nicy-metaint: %d\r\n\r\n' % METAINT,
                        [LATIN1], 'latin-1', None)
        elif path == '/drop':
            with lock:
                state['drops'] += 1
                first = state['drops'] == 1
            self.stream(n, b'HTTP/1.0 200 OK\r\nContent-Type: audio/mpeg\r\nicy-br: 128\r\n\r\n', None, None,
                        40960 if first else None)
        elif path == '/moved':
            send(b'HTTP/1.0 302 Found\r\nLocation: %s/stream\r\n\r\n' % here.encode())
        elif path == '/circle':
            send(b'HTTP/1.0 301 Moved Permanently\r\nLocation: %s/circle\r\n\r\n' % here.encode())
        elif path == '/secure':
            send(b'HTTP/1.0 302 Found\r\nLocation: https://example.invalid/stream\r\n\r\n')
        elif path == '/list.pls':
            body = b'[playlist]\nNumberOfEntries=1\nFile1=%s/icy\nTitle1=Shoutcast One\nLength1=-1\n' % here.encode()
            send(b'HTTP/1.0 200 OK\r\nContent-Type: audio/x-scpls\r\nContent-Length: %d\r\n\r\n' % len(body) + body)
        elif path == '/page':
            send(b'HTTP/1.0 200 OK\r\nContent-Type: text/html; charset=utf-8\r\n\r\n<html>not a station</html>')
        else:
            send(b'HTTP/1.0 404 Not Found\r\nContent-Type: text/plain\r\n\r\nno such station\n')

    def stream(self, n, head, titles, encoding, stop_after):
        """the MP3 again and again at the rate, metadata after every METAINT bytes when titles are given"""
        data = self.server.mp3
        rate = self.server.rate
        sent = 0
        at = 0
        left = METAINT
        blocks = 0
        audio = open('%s.%d' % (self.server.log, n), 'wb')
        try:
            self.request.sendall(head)
            start = time.time()
            while stop_after is None or sent < stop_after:
                k = min(4096, len(data) - at)
                if titles is not None:
                    k = min(k, left)
                piece = data[at:at + k]
                out = piece
                at = (at + k) % len(data)
                sent += k
                if titles is not None:
                    left -= k
                    if left == 0:
                        # a title at the first block and then every eighth, an empty block between
                        title = titles[(blocks // 8) % len(titles)]
                        out = piece + (meta(title, encoding) if blocks % 8 == 0 else b'\0')
                        blocks += 1
                        left = METAINT
                self.request.sendall(out)
                audio.write(piece)
                audio.flush()
                ahead = sent / rate - (time.time() - start)
                if ahead > 0:
                    time.sleep(ahead)
        except OSError:
            pass
        finally:
            audio.close()


class Server(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True


def station_list(address, port):
    here = 'http://%s:%d' % (address, port)
    return '\n'.join([
        '# the test stations of tools/lisa/a68radio/radiotest.py',
        '[Test]',
        'Icecast with titles = %s/stream' % here,
        'Shoutcast one = %s/icy' % here,
        'Moved = %s/moved' % here,
        'Playlist = %s/list.pls' % here,
        'Dropped once = %s/drop' % here,
        '[Test/Failures]',
        'Missing = %s/missing' % here,
        'A page = %s/page' % here,
        'Round in a circle = %s/circle' % here,
        'Secure = %s/secure' % here,
        'Nobody there = http://%s:%d/stream' % (address, port + 1),
        '[]',
        'At the top = %s/stream' % here,
    ]) + '\n'


def main(argv):
    if len(argv) == 3 and argv[0] == 'list':
        sys.stdout.write(station_list(argv[1], int(argv[2])))
        return 0
    if len(argv) not in (4, 6) or (len(argv) == 6 and argv[4] != '--rate'):
        sys.stderr.write('usage: radiotest.py MP3 ADDRESS PORT LOG [--rate BYTES] | list ADDRESS PORT\n')
        return 2
    server = Server((argv[1], int(argv[2])), Station)
    with open(argv[0], 'rb') as f:
        server.mp3 = f.read()
    server.rate = int(argv[5]) if len(argv) == 6 else 16000
    server.log = argv[3]
    open(server.log, 'w').close()
    sys.stderr.write('radiotest.py: on %s:%s\n' % (argv[1], argv[2]))
    server.serve_forever()
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
