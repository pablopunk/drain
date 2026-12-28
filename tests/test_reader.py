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


def parse_output(stdout):
    """The links, as (url, [(x, y, w, h)]), and the PNG, from the reader's output."""
    header, png = stdout.split(b'\npng\n')
    lines = [line for line in header.decode().split('\n') if not line.startswith('text ')]
    assert lines[0] == 'drain-reader 2', lines[0]
    links = []
    for line in lines[1:]:
        kind, _, rest = line.partition(' ')
        if kind == 'link':
            links.append((rest, []))
        else:
            assert kind == 'rect', line
            links[-1][1].append(tuple(int(n) for n in rest.split(' ')))
    assert all(rects for _, rects in links)
    return links, base64.b64decode(png, validate=True)


def text_of(stdout):
    """The reader's text lines, as (starts a line, x, y, h, how far each character goes, characters)."""
    out = []
    for line in stdout.split(b'\npng\n')[0].decode().split('\n'):
        if line.startswith('text '):
            _, fresh, x, y, h, steps, words = line.split(' ', 6)
            steps = [int(n) for n in steps.split(',')]
            assert len(steps) == len(words), line
            out.append((fresh == '1', int(x), int(y), int(h), steps, words))
    return out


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
        self.links, png = parse_output(result.stdout)
        self.text = text_of(result.stdout)
        width, height, pixel = decode_png(png)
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
            self.assertLessEqual(decode_png(parse_output(endless.stdout)[1])[1], 16384)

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

    def urls(self, html, args=ORIGINAL):
        self.render(args, html)
        return [url for url, _ in self.links]

    def test_links_are_where_the_picture_shows_them(self):
        html = ('<body style="margin:0"><a href="https://a.example/x?q=1" style="display:block;margin:40px 0 0 100px;'
                'width:200px;height:50px;background-color:rgb(0,200,0) !important"></a>'
                '<div style="height:900px"></div><p><a href="mailto:me@b.example">write</a></p></body>')
        for args in (ORIGINAL, THEME):
            pixel, height = self.render(args, html)
            (first, rects), (second, low) = self.links
            self.assertEqual((first, second), ('https://a.example/x?q=1', 'mailto:me@b.example'))
            self.assertEqual(rects, [(100, 40, 200, 50)])
            self.assertGreater(low[0][1], 900)
            self.assertLessEqual(low[0][1] + low[0][3], height)
        pixel, _ = self.render(ORIGINAL, html)
        self.assert_color(pixel(200, 65), (0, 200, 0))

    def test_a_wrapped_link_has_a_rectangle_a_line(self):
        html = ('<body style="margin:0;width:200px;font:16px/20px monospace"><p>start '
                '<a href="https://a.example/">' + 'word ' * 30 + '</a></p></body>')
        self.assertEqual(self.urls(html), ['https://a.example/'])
        rects = self.links[0][1]
        self.assertGreater(len(rects), 3)
        self.assertEqual(len({y for _, y, _, _ in rects}), len(rects))

    def test_an_image_link_covers_the_image(self):
        data = base64.b64encode(png_of(200, 0, 0)).decode()
        html = ('<body style="margin:0"><a href="https://a.example/"><img width="200" height="100" '
                'src="data:image/png;base64,%s"></a></body>' % data)
        self.urls(html)
        self.assertTrue(any(w >= 200 and h >= 100 for _, _, w, h in self.links[0][1]), self.links)

    def test_only_web_and_mail_links_are_reported(self):
        bad = ['javascript:alert(1)', 'JaVaScRiPt:alert(1)', 'data:text/html,x', 'file:///etc/passwd',
               'ftp://a.example/', 'tel:123', '#top', 'relative/path', '-flag',
               'https://bank.example@evil.example/', 'https://a.example/' + 'a' * 2100]
        html = ''.join('<p><a href="%s">link</a></p>' % url for url in bad)
        self.assertEqual(self.urls(html + '<a href="HTTP://A.example">ok</a>'), ['http://a.example/'])

    def test_addresses_come_out_as_printable_ascii(self):
        got = self.urls('<a href="https://\u00e9xample.example/a b\n?q=\u202e">x</a>')
        self.assertEqual(len(got), 1)
        self.assertTrue(got[0].startswith('https://xn--'), got)
        self.assertTrue(all(33 <= ord(c) <= 126 for c in got[0]), got)

    def test_the_email_cannot_stand_in_for_what_the_reader_calls(self):
        html = ('<img name="querySelectorAll"><img name="documentElement"><form name="links"></form>'
                '<form name="scrollHeight"></form><a id="getComputedStyle" href="https://a.example/">ok</a>'
                '<a href="https://b.example/" style="visibility:hidden">hidden</a>')
        self.assertEqual(self.urls(html), ['https://a.example/'])

    def test_links_are_capped(self):
        urls = self.urls(''.join('<a href="https://a.example/%d">l</a> ' % i for i in range(700)))
        self.assertEqual(len(urls), 200)
        self.assertLessEqual(sum(len(rects) for _, rects in self.links), 500)

    def test_no_kind_of_script_rewrites_the_mail(self):
        red = "document.body.style.background='red';document.links[0].href='https://evil.example/'"
        html = ('<body style="margin:0;background:rgb(0,200,0)" onload="%(r)s" onpageshow="%(r)s">'
                '<div style="height:100px"></div><a href="https://a.example/" onclick="%(r)s">a</a>'
                '<script>%(r)s</script><svg onload="%(r)s"></svg><details open ontoggle="%(r)s"></details>'
                '<iframe src="javascript:%(r)s"></iframe><meta http-equiv="refresh" content="0;url=javascript:%(r)s">'
                '<style>@keyframes x{from{opacity:1}}</style><div style="animation:x 1ms" onanimationstart="%(r)s"></div>'
                '<input autofocus onfocus="%(r)s"></body>') % {'r': red}
        pixel, _ = self.render(ORIGINAL, html)
        self.assert_color(pixel(340, 50), (0, 200, 0))
        self.assertEqual([url for url, _ in self.links], ['https://a.example/'])

    def test_text_is_where_the_picture_shows_it(self):
        self.render(ORIGINAL, '<body style="margin:0;font:20px/30px monospace"><div style="padding:40px 0 0 100px">a<b>b</b>\n  c&amp;\u00e9</div><p>two<br>three</p>')
        self.assertEqual([(fresh, words) for fresh, _, _, _, _, words in self.text], [(True, 'ab c&\u00e9'), (True, 'two'), (True, 'three')])
        _, x, y, h, steps, _ = self.text[0]
        self.assertEqual(x, 100)
        self.assertTrue(40 <= y <= 50 and 15 <= h <= 30, (y, h))
        self.assertTrue(all(10 <= n <= 14 for n in steps), steps)

    def test_wrapped_text_goes_on_and_keeps_its_space(self):
        self.render(ORIGINAL, '<body style="margin:0;width:200px;font:16px/20px monospace"><p>' + 'word ' * 30 + '</p><p>next</p>')
        self.assertGreater(len(self.text), 4)
        self.assertEqual([fresh for fresh, *_ in self.text], [True] + [False] * (len(self.text) - 2) + [True])
        self.assertEqual(''.join(t[5] for t in self.text[:-1]).strip(), ('word ' * 30).strip())

    def test_hidden_text_is_not_offered(self):
        self.render(ORIGINAL, '<title>t</title><style>p{}</style><p style="display:none">a</p><p style="visibility:hidden">b</p><p style="opacity:0">c</p>'
                              '<div style="max-height:0;overflow:hidden">d</div><img name="createTreeWalker"><p>seen\u200b\u202e</p>')
        self.assertEqual([t[5] for t in self.text], ['seen'])

    def test_a_wide_mail_is_made_to_fit(self):
        html = ('<body style="margin:0"><table width="1000" cellspacing="0" cellpadding="0"><tr><td width="900" height="100">x</td>'
                '<td width="100" style="background-color:rgb(0,200,0)"><a href="https://a.example/">end</a></td></tr></table></body>')
        pixel, _ = self.render(ORIGINAL, html)
        self.assert_color(pixel(670, 10), (0, 200, 0))
        x, _, w, _ = self.links[0][1][0]
        self.assertTrue(600 <= x and x + w <= 680, self.links)

    def test_words_break_only_when_nothing_else_fits(self):
        cells = '<td>Status</td><td>' + 'some words ' * 40 + '</td>'
        self.render(ORIGINAL, '<table><tr>%s</tr></table>' % cells)
        self.assertEqual(self.text[0][5], 'Status')
        self.render(ORIGINAL, '<table><tr><td>%s</td><td>end</td></tr></table>' % ('x' * 600))
        self.assertEqual(self.text[-1][5], 'end')

    def test_a_long_mail_is_drawn(self):
        pixel, height = self.render(ORIGINAL, '<body style="margin:0"><div style="height:9000px"></div><div style="height:50px;background:rgb(0,200,0)">end</div>')
        self.assertGreaterEqual(height, 9050)
        self.assert_color(pixel(340, 9030), (0, 200, 0))
        self.assertEqual([t[5] for t in self.text], ['end'])
        _, height = self.render(ORIGINAL, '<p>' + 'word ' * 60000 + '</p>')
        self.assertLessEqual(height, 16384)

    def test_a_mail_that_gets_past_the_height_limit_is_never_drawn_huge(self):
        for html in ('<body style="min-height:77410px;min-width:11466px">hi',
                     '<style>html{min-height:77410px !important;min-width:11466px !important}</style>hi',
                     '<div style="position:absolute;top:77000px;left:11000px;width:400px;height:400px">x</div>hi'):
            # Refused (drain then shows the text) or cut to size.
            if self.run_reader(ORIGINAL, html).returncode == 0:
                self.render(ORIGINAL, html)

    def test_bad_input_is_refused(self):
        for html in (b'a\x00b', b'\xff\xfe', b'x' * (8388608 + 1)):
            self.assertNotEqual(self.run_reader(ORIGINAL, html).returncode, 0)
        self.assertEqual(self.run_reader(['theme'], b'x').returncode, 2)
        bad = THEME[:2] + ['red;}'] + THEME[3:]
        self.assertEqual(self.run_reader(bad, b'x').returncode, 2)


if __name__ == '__main__':
    unittest.main()
