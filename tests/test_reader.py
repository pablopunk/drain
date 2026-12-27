"""The HTML reader's protocol and guarantees, the same for every platform's reader.

Set DRAIN_READER to the built `drain-html-reader`; without it these are skipped. Linux needs a
display (a headless compositor or Xvfb will do).
"""
import base64
import os
import socket
import struct
import subprocess
import threading
import unittest
import zlib

READER = os.environ.get('DRAIN_READER')
# mode scheme background text accent muted
THEME = ['theme', 'dark', 'rgb(16,32,48)', 'rgb(220,220,220)', 'rgb(255,214,10)', 'rgb(138,138,141)']
ORIGINAL = ['original'] + THEME[1:]


def decode_png(data):
    """Width, height and a pixel function for an 8- or 16-bit RGB(A) PNG."""
    assert data[:8] == b'\x89PNG\r\n\x1a\n', 'not a PNG'
    at, idat = 8, b''
    while at < len(data):
        length, kind = struct.unpack('>I4s', data[at:at + 8])
        body = data[at + 8:at + 8 + length]
        if kind == b'IHDR':
            width, height, depth, color, _, _, interlace = struct.unpack('>IIBBBBB', body)
        elif kind == b'IDAT':
            idat += body
        at += 12 + length
    assert depth in (8, 16) and color in (2, 6) and interlace == 0, (depth, color, interlace)
    step = (3 if color == 2 else 4) * depth // 8
    stride = width * step
    raw = zlib.decompress(idat)
    rows, previous = [], bytearray(stride)
    for y in range(height):
        kind = raw[y * (stride + 1)]
        row = bytearray(raw[y * (stride + 1) + 1:(y + 1) * (stride + 1)])
        for i in range(stride):
            a = row[i - step] if i >= step else 0
            b = previous[i]
            c = previous[i - step] if i >= step else 0
            if kind == 1:
                row[i] = (row[i] + a) & 255
            elif kind == 2:
                row[i] = (row[i] + b) & 255
            elif kind == 3:
                row[i] = (row[i] + (a + b) // 2) & 255
            elif kind == 4:
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                row[i] = (row[i] + (a if pa <= pb and pa <= pc else b if pb <= pc else c)) & 255
        rows.append(row)
        previous = row

    def pixel(x, y):
        return tuple(rows[y][x * step + k * depth // 8] for k in range(3))

    return width, height, pixel


def png_of(r, g, b):
    def chunk(kind, body):
        return struct.pack('>I', len(body)) + kind + body + struct.pack('>I', zlib.crc32(kind + body))

    header = struct.pack('>IIBBBBB', 1, 1, 8, 2, 0, 0, 0)
    return b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', header) + chunk(b'IDAT', zlib.compress(bytes([0, r, g, b]))) + chunk(b'IEND', b'')


class Trap:
    """A port that counts every connection made to it: nothing in an email may reach one."""

    def __init__(self):
        self.hits = []
        self.socket = socket.socket()
        self.socket.bind(('127.0.0.1', 0))
        self.socket.listen(64)
        self.url = 'http://127.0.0.1:%d' % self.socket.getsockname()[1]
        threading.Thread(target=self.serve, daemon=True).start()

    def serve(self):
        while True:
            try:
                connection, _ = self.socket.accept()
            except OSError:
                return
            connection.settimeout(1)
            try:
                self.hits.append(connection.recv(200).split(b'\r\n')[0])
            except OSError:
                self.hits.append(b'(a connection that sent nothing)')
            connection.close()

    def close(self):
        self.socket.close()


@unittest.skipUnless(READER, 'DRAIN_READER is not set')
class ReaderTests(unittest.TestCase):
    def run_reader(self, args, html):
        data = html if isinstance(html, bytes) else html.encode()
        return subprocess.run([READER, *args], input=data, capture_output=True, timeout=40)

    def render(self, args, html):
        result = self.run_reader(args, html)
        self.assertEqual(result.returncode, 0, result.stderr.decode(errors='replace')[-2000:])
        width, height, pixel = decode_png(base64.b64decode(result.stdout, validate=True))
        self.assertEqual(width % 680, 0, width)
        self.assertLessEqual(width, 2048)
        self.assertLessEqual(height, 16384)
        self.assertLessEqual(width * height, 16000000)
        scale = width // 680
        return lambda x, y: pixel(x * scale, y * scale), height // scale

    def assert_color(self, got, want):
        self.assertTrue(all(abs(g - w) <= 6 for g, w in zip(got, want)), 'got %s, wanted %s' % (got, want))

    BLOCK = '<body style="margin:0"><div style="width:680px;height:100px;background-color:rgb(0,200,0) !important"></div></body>'

    def test_original_colors_are_the_emails(self):
        pixel, _ = self.render(ORIGINAL, self.BLOCK)
        self.assert_color(pixel(340, 50), (0, 200, 0))

    def test_theme_colors_replace_the_emails_even_inline_important_ones(self):
        pixel, _ = self.render(THEME, self.BLOCK)
        self.assert_color(pixel(340, 50), (16, 32, 48))

    def test_theme_colors_beat_a_specific_stylesheet(self):
        html = '<style>body div#a.b{background-color:rgb(0,200,0) !important}</style><body style="margin:0"><div id="a" class="b" style="height:100px"></div>'
        pixel, _ = self.render(THEME, html)
        self.assert_color(pixel(340, 50), (16, 32, 48))

    def test_height_follows_the_document(self):
        _, short = self.render(ORIGINAL, '<p>hello</p>')
        self.assertLess(short, 400)
        _, tall = self.render(ORIGINAL, '<div style="height:1500px">tall</div>')
        self.assertGreaterEqual(tall, 1500)
        # Cut short, or refused so the app shows the plain text; never an unbounded image.
        endless = self.run_reader(ORIGINAL, '<div style="height:90000px">endless</div>')
        if endless.returncode == 0:
            self.assertLessEqual(decode_png(base64.b64decode(endless.stdout))[1], 16384)

    def test_scripts_never_run(self):
        red = "document.body.innerHTML='<div style=&quot;height:400px;background:red&quot;></div>'"
        html = ('<body style="margin:0;background:rgb(0,200,0);height:400px" onload="%s"><div style="height:100px"></div>'
                '<img src="x:" onerror="%s"><script>%s</script></body>') % (red, red, red.replace('&quot;', '"'))
        pixel, _ = self.render(ORIGINAL, html)
        self.assert_color(pixel(340, 50), (0, 200, 0))

    def test_inline_data_images_show(self):
        data = base64.b64encode(png_of(200, 0, 0)).decode()
        pixel, _ = self.render(ORIGINAL, '<body style="margin:0"><img width="200" height="100" style="display:block" src="data:image/png;base64,%s">' % data)
        self.assert_color(pixel(100, 50), (200, 0, 0))

    def test_nothing_remote_is_requested(self):
        trap = Trap()
        self.addCleanup(trap.close)
        u = trap.url
        html = f'''<html><head>
<meta http-equiv="Content-Security-Policy" content="default-src *">
<meta http-equiv="x-dns-prefetch-control" content="on">
<meta http-equiv="refresh" content="0;url={u}/refresh">
<link rel="stylesheet" href="{u}/sheet"><link rel="preconnect" href="{u}"><link rel="dns-prefetch" href="{u}">
<link rel="preload" as="image" href="{u}/preload"><link rel="prefetch" href="{u}/prefetch"><link rel="prerender" href="{u}/prerender">
<link rel="icon" href="{u}/icon"><link rel="modulepreload" href="{u}/module">
<base href="{u}/base/">
<style>@import url({u}/import); @font-face {{ font-family: far; src: url({u}/font) }}
body {{ font-family: far; background-image: url({u}/background) }} li {{ list-style-image: url({u}/bullet) }}</style>
<script src="{u}/script"></script></head><body background="{u}/body">
<img src="{u}/img"><img srcset="{u}/srcset 1x, {u}/srcset2 2x"><img src="relative"><picture><source srcset="{u}/source"><img src="{u}/fallback"></picture>
<iframe src="{u}/frame"></iframe><frame src="{u}/frame2"><object data="{u}/object"></object><embed src="{u}/embed">
<video poster="{u}/poster" src="{u}/video" autoplay></video><audio src="{u}/audio" autoplay preload="auto"></audio>
<input type="image" src="{u}/input"><svg width="10" height="10"><image href="{u}/svg"/><use href="{u}/use#a"/></svg>
<ul><li>text in a font from far away</li></ul><a href="{u}/link" ping="{u}/ping">link</a>
<form action="{u}/form" id="f"><button>go</button></form></body></html>'''
        for args in (ORIGINAL, THEME):
            self.render(args, html)
        self.assertEqual(trap.hits, [])

    def test_bad_input_is_refused(self):
        for html in (b'a\x00b', b'\xff\xfe', b'x' * (8388608 + 1)):
            self.assertNotEqual(self.run_reader(ORIGINAL, html).returncode, 0)
        self.assertEqual(self.run_reader(['theme'], b'x').returncode, 2)
        bad = THEME[:2] + ['red;}'] + THEME[3:]
        self.assertEqual(self.run_reader(bad, b'x').returncode, 2)


if __name__ == '__main__':
    unittest.main()
