"""Remote images in HTML mail: what is listed, what is fetched and how, and what is shown.

The fetcher is compiled here from tools/drain-images.h with its test hook, which no shipped binary
has: `*.public.test` and `*.example` then mean the fake server below. Set DRAIN_READER to also
test the built reader (and that it has no such hook).
"""
import base64
import http.server
import os
import shutil
import struct
import subprocess
import tempfile
import threading
import time
import unittest
import zlib
from pathlib import Path

from tests.test_reader import ORIGINAL, READER, THEME, decode_png, parse_output

ROOT = Path(__file__).resolve().parent.parent
HARNESS = r'''
#define _DEFAULT_SOURCE
#include "drain-images.h"
int main(int argc, char **argv) {
    if (argc == 3 && !strcmp(argv[1], "check")) { puts(di_public_text(argv[2]) ? "public" : "refused"); return 0; }
    di_main();
}
'''


def png(width, height, color=(200, 0, 0), padding=0):
    def chunk(kind, body):
        return struct.pack('>I', len(body)) + kind + body + struct.pack('>I', zlib.crc32(kind + body))

    header = struct.pack('>IIBBBBB', width, height, 8, 2, 0, 0, 0)
    rows = (b'\x00' + bytes(color) * width) * height
    extra = chunk(b'tEXt', b'x\x00' + b'a' * padding) if padding else b''
    return b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', header) + extra + chunk(b'IDAT', zlib.compress(rows)) + chunk(b'IEND', b'')


GIF = b'GIF89a' + struct.pack('<HH', 30, 20) + b'\x00\x00\x00;'
JPEG = b'\xff\xd8\xff\xe0\x00\x04ab\xff\xc0\x00\x0b\x08' + struct.pack('>HH', 20, 30) + b'\x01\x11\x00\xff\xd9'
WEBP = b'RIFF\x1a\x00\x00\x00WEBPVP8X\x0a\x00\x00\x00\x00\x00\x00\x00' + (29).to_bytes(3, 'little') + (19).to_bytes(3, 'little')


class Server:
    """The fake image host. Records every request it gets."""

    def __init__(self):
        requests = self.requests = []
        routes = self.routes = {
            '/a.png': png(30, 20), '/a.gif': GIF, '/a.jpg': JPEG, '/a.webp': WEBP,
            '/one.png': png(1, 1), '/two.png': png(2, 2), '/strip.png': png(1, 40),
            '/svg': b'<svg xmlns="http://www.w3.org/2000/svg"/>', '/html.png': b'<html>no</html>',
            '/big.png': png(30, 20, padding=5 * 1024 * 1024), '/huge.png': png(30, 20)[:16] + struct.pack('>II', 60000, 60000) + png(30, 20)[24:],
        }

        class Handler(http.server.BaseHTTPRequestHandler):
            def log_message(self, *args):
                pass

            def do_GET(self):
                requests.append((self.path, {k.lower(): v for k, v in self.headers.items()}))
                if self.path.startswith('/to?'):
                    self.send_response(302)
                    self.send_header('Location', self.path[4:])
                    self.send_header('Set-Cookie', 'seen=1')
                    self.end_headers()
                    return
                if self.path == '/slow.png':
                    time.sleep(14)
                body = routes.get(self.path.split('?')[0])
                self.send_response(200 if body is not None else 404)
                self.send_header('Content-Type', 'image/png')
                self.send_header('Set-Cookie', 'seen=1')
                self.end_headers()
                try:
                    self.wfile.write(body or b'')
                except OSError:
                    pass

        self.server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), Handler)
        self.server.daemon_threads = True
        self.server.handle_error = lambda *args: None
        self.port = self.server.server_address[1]
        threading.Thread(target=self.server.serve_forever, daemon=True).start()

    def close(self):
        self.server.shutdown()
        self.server.server_close()


def build(folder, name, *flags):
    source = Path(folder) / 'harness.c'
    source.write_text(HARNESS)
    program = str(Path(folder) / name)
    subprocess.run(['cc', '-std=c11', '-O1', '-Wall', '-Wextra', '-Werror', '-pthread', *flags,
                    '-I', str(ROOT / 'tools'), str(source), '-o', program], check=True)
    return program


@unittest.skipUnless(shutil.which('cc') and shutil.which('curl'), 'needs cc and curl')
class FetchTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        folder = tempfile.mkdtemp(prefix='drain-images-')
        cls.addClassCleanup(shutil.rmtree, folder)
        cls.hooked = build(folder, 'hooked', '-DDRAIN_IMAGES_TEST_HOOK')
        cls.shipped = build(folder, 'shipped')

    def setUp(self):
        self.server = Server()
        self.addCleanup(self.server.close)

    def fetch(self, urls, program=None):
        env = dict(os.environ, DRAIN_TEST_IMAGE_PORT=str(self.server.port),
                   http_proxy='http://127.0.0.1:9', https_proxy='http://127.0.0.1:9')
        args = [program or self.hooked] + (['images'] if program == READER and READER else [])
        out = subprocess.run(args, input=''.join(u + '\n' for u in urls).encode(), env=env,
                             capture_output=True, timeout=60, check=True).stdout.decode()
        return dict(line.split('\t', 1) for line in out.splitlines())

    def paths(self):
        return [path for path, _ in self.server.requests]

    def test_each_raster_type_comes_back_as_data(self):
        urls = ['https://img.public.test/a.' + e for e in ('png', 'gif', 'jpg', 'webp')]
        got = self.fetch(urls)
        for url, kind in zip(urls, ('png', 'gif', 'jpeg', 'webp')):
            self.assertTrue(got[url].startswith('data:image/%s;base64,' % kind), got[url][:60])
        self.assertEqual(base64.b64decode(got[urls[0]].split(',')[1]), self.server.routes['/a.png'])

    def test_nothing_about_the_user_is_sent(self):
        # The first answer sets a cookie and redirects; the next request must not carry it.
        url = 'https://img.public.test/to?https://cdn.public.test/a.png?u=1'
        self.assertTrue(self.fetch([url])[url].startswith('data:'))
        self.assertEqual(len(self.server.requests), 2)
        for _, headers in self.server.requests:
            self.assertEqual(set(headers), {'host', 'user-agent', 'accept'}, headers)
            self.assertEqual(headers['user-agent'], 'Mozilla/5.0')

    def test_trackers_are_not_had(self):
        small = ['https://img.public.test/one.png', 'https://img.public.test/two.png']
        known = ['https://x.awstrack.me/I0/1', 'https://www.facebook.com/tr?id=1', 'https://shop.public.test/track/open.php?u=1',
                 'https://u1.ct.public.test/wf/open?upn=1', 'https://www.google-analytics.com/collect?v=1']
        strip = 'https://img.public.test/strip.png'
        after = 'https://img.public.test/to?https://x.public.test/track/open.php'
        got = self.fetch(small + known + [strip, after])
        for url in small + known + [after]:
            self.assertEqual(got[url], 'tracker', url)
        self.assertTrue(got[strip].startswith('data:'), '1x40 is a background, not a tracker')
        self.assertFalse([p for p in self.paths() if 'open' in p and not p.startswith('/to?')], self.paths())

    def test_a_query_string_alone_blocks_nothing(self):
        url = 'https://img.public.test/a.png?utm_source=mail&open=1&uid=123456'
        self.assertTrue(self.fetch([url])[url].startswith('data:'))

    def test_private_addresses_are_refused_directly_and_through_redirects(self):
        here = '127.0.0.1:%d/a.png' % self.server.port
        direct = ['http://' + here, 'https://' + here, 'https://2130706433/a.png', 'https://0x7f.0.0.1/a.png',
                  'https://127.1/a.png', 'https://[::1]/a.png', 'https://localhost/a.png',
                  'https://a.inside.test/a.png', 'https://user@img.public.test/a.png',
                  'https://img.public.test:%d/a.png' % self.server.port, 'file:///etc/passwd', 'ftp://img.public.test/a']
        for url, result in self.fetch(direct).items():
            self.assertEqual(result, 'failed', url)
        self.assertEqual(self.paths(), [])
        onward = ['https://img.public.test/to?http://' + here, 'https://img.public.test/to?https://a.inside.test/a.png',
                  'https://img.public.test/to?https://10.0.0.1/a.png', 'https://img.public.test/to?file:///etc/passwd']
        for url, result in self.fetch(onward).items():
            self.assertEqual(result, 'failed', url)
        self.assertNotIn('/a.png', self.paths())

    def test_redirects_are_limited(self):
        url = 'https://img.public.test/to?' * 8 + 'https://img.public.test/a.png'
        self.assertEqual(self.fetch([url])[url], 'failed')
        self.assertEqual(len(self.server.requests), 4)

    def test_oversized_wrong_type_missing_and_slow_images_fail(self):
        urls = ['https://img.public.test/' + p for p in ('big.png', 'huge.png', 'svg', 'html.png', 'none.png', 'slow.png')]
        start = time.monotonic()
        got = self.fetch(urls + ['https://img.public.test/a.png'])
        self.assertLess(time.monotonic() - start, 13)
        for url in urls:
            self.assertEqual(got[url], 'failed', url)
        self.assertTrue(got['https://img.public.test/a.png'].startswith('data:'))

    def test_the_count_and_the_total_are_capped(self):
        self.server.routes['/mb.png'] = png(30, 20, padding=3 * 1024 * 1024)
        got = self.fetch(['https://img.public.test/mb.png?%d' % i for i in range(8)])
        self.assertEqual(sum(v.startswith('data:') for v in got.values()), 5)
        self.assertEqual(len(self.fetch(['https://img.public.test/a.png?%d' % i for i in range(150)])), 100)

    def test_which_addresses_are_public(self):
        def check(ip):
            return subprocess.run([self.shipped, 'check', ip], capture_output=True, check=True).stdout.decode().strip()

        for ip in ('0.0.0.0', '10.1.2.3', '100.64.0.1', '127.0.0.1', '169.254.169.254', '172.31.255.255', '192.168.1.1',
                   '198.18.0.1', '224.0.0.1', '255.255.255.255', '::', '::1', 'fe80::1', 'fc00::1', 'fd12::1', 'ff02::1',
                   '::ffff:127.0.0.1', '::ffff:8.8.8.8', '2001:db8::1', '2001::1', '2002:7f00:1::', '64:ff9b::7f00:1'):
            self.assertEqual(check(ip), 'refused', ip)
        for ip in ('8.8.8.8', '1.1.1.1', '172.32.0.1', '2606:4700:4700::1111', '64:ff9b::808:808'):
            self.assertEqual(check(ip), 'public', ip)

    def test_a_shipped_build_has_no_test_hook(self):
        urls = ['https://img.public.test/a.png', 'https://images.ramen.example/a.png', 'http://127.0.0.1:%d/a.png' % self.server.port]
        for program in [self.shipped] + ([READER] if READER else []):
            self.assertEqual(set(self.fetch(urls, program).values()), {'failed'})
        self.assertEqual(self.paths(), [])


def report(stdout):
    """The images listed, and the tracker and failure counts, from a render's header."""
    images, counts = [], {'trackers': 0, 'failed': 0}
    for line in stdout.split(b'\npng\n')[0].decode().split('\n')[1:]:
        kind, _, rest = line.partition(' ')
        if kind == 'image':
            images.append(rest)
        elif kind in counts:
            counts[kind] = int(rest)
    return images, counts['trackers'], counts['failed']


def data(width, height, color):
    return 'data:image/png;base64,' + base64.b64encode(png(width, height, color)).decode()


@unittest.skipUnless(READER, 'DRAIN_READER is not set')
class RenderTests(unittest.TestCase):
    def render(self, html, supplied=None, args=ORIGINAL):
        stdin = html.encode()
        if supplied:
            stdin += b'\0' + ''.join('%s\t%s\n' % pair for pair in supplied.items()).encode()
        result = subprocess.run([READER, *args], input=stdin, capture_output=True, timeout=40)
        self.assertEqual(result.returncode, 0, result.stderr.decode(errors='replace')[-2000:])
        # parse_output takes links only, so drain's other lines are left out for it.
        head, picture = result.stdout.split(b'\npng\n')
        links = [l for l in head.split(b'\n') if not l.startswith((b'image ', b'trackers ', b'failed '))]
        self.links, image = parse_output(b'\n'.join(links) + b'\npng\n' + picture)
        width, height, pixel = decode_png(image)
        scale = width // 680
        self.pixel = lambda x, y: pixel(x * scale, y * scale)
        self.height = height // scale
        return report(result.stdout)

    def assert_color(self, x, y, want):
        got = self.pixel(x, y)
        self.assertTrue(all(abs(g - w) <= 8 for g, w in zip(got, want)), 'at %d,%d got %s, wanted %s' % (x, y, got, want))

    MAIL = '''<body style="margin:0;background-color:#ffffff">
<img src="https://cdn.public.test/plain.png" alt="plain">
<img src="//cdn.public.test/relative-scheme.png">
<img srcset="https://cdn.public.test/s1.png 1x, https://cdn.public.test/s2.png 2x, https://cdn.public.test/s3.png 3x">
<img src="https://cdn.public.test/small.png" srcset="https://cdn.public.test/w400.png 400w, https://cdn.public.test/w1400.png 1400w, https://cdn.public.test/w4000.png 4000w">
<picture><source srcset="https://cdn.public.test/source.png"><img src="https://cdn.public.test/fallback.png"></picture>
<table><tr><td background="https://cdn.public.test/attr.png" style="height:20px">x</td></tr></table>
<div style="background-image:url(https://cdn.public.test/css.png);height:20px"></div>
<style>.sheet{background:url('https://cdn.public.test/sheet.png?a=1&b=2') no-repeat;height:20px}.dot{width:1px;height:1px}</style>
<div class="sheet"></div>
<img src="https://cdn.public.test/attr1.gif" width="1" height="1">
<img src="https://cdn.public.test/style1.gif" style="width:2px;height:2px">
<img src="https://cdn.public.test/sheet1.gif" class="dot">
<img src="https://open.mailtrack.io/x.png" alt="tracker alt">
<img src="https://shop.public.test/track/open.php?u=1">
<div style="display:none"><img src="https://cdn.public.test/hidden.png"></div>
<img src="https://cdn.public.test/spacer.png" width="600" height="1">
<img src="cid:logo@mail">
</body>'''
    LISTED = ['plain.png', 'relative-scheme.png', 's2.png', 'w1400.png', 'source.png', 'attr.png', 'css.png', 'sheet.png?a=1&b=2']

    def test_what_is_listed(self):
        images, trackers, failed = self.render(self.MAIL)
        self.assertEqual(sorted(images), sorted('https://cdn.public.test/' + n for n in self.LISTED))
        self.assertEqual((trackers, failed), (5, 0))

    def test_theme_colors_show_no_backgrounds_so_list_none(self):
        images, _, _ = self.render(self.MAIL, args=THEME)
        self.assertEqual(len(images), 5)

    def test_a_blocked_image_leaves_no_box(self):
        html = '<body style="margin:0"><img src="https://cdn.public.test/a.png" width="600" height="400" style="border:2px solid">'
        self.render(html)
        self.assertLess(self.height, 300)

    BLUE, GREEN = (0, 0, 220), (0, 200, 0)
    PICTURES = ('<body style="margin:0"><a href="https://a.example/shop"><img src="https://cdn.public.test/blue.png" '
                'style="display:block"></a><img src="cid:logo%40mail" style="display:block">'
                '<div style="background-image:url(https://cdn.public.test/green.png);height:100px"></div>'
                '<p style="margin:0"><a href="https://a.example/after">after</a></p>')

    def test_supplied_images_show_and_move_the_links(self):
        self.render(self.PICTURES)
        before = dict(self.links)
        self.assertEqual(set(before), {'https://a.example/shop', 'https://a.example/after'}, 'a picture link stays openable')
        supplied = {'https://cdn.public.test/blue.png': data(300, 200, self.BLUE),
                    'cid:logo@mail': data(100, 100, (220, 0, 0)),
                    'https://cdn.public.test/green.png': data(10, 10, self.GREEN)}
        images, _, _ = self.render(self.PICTURES, supplied)
        self.assertEqual(images, [])
        self.assert_color(150, 100, self.BLUE)
        self.assert_color(50, 250, (220, 0, 0))
        self.assert_color(500, 350, self.GREEN)
        after = dict(self.links)
        self.assertEqual([(y, h) for _, y, _, h in after['https://a.example/shop']], [(0, 200)])
        self.assertGreaterEqual(after['https://a.example/after'][0][1], 400)

    def test_srcset_and_background_attribute_take_the_data(self):
        html = ('<body style="margin:0"><img style="display:block;width:100px" srcset="https://cdn.public.test/x.png 2x">'
                '<table cellspacing="0" cellpadding="0"><tr><td background="https://cdn.public.test/y.png" width="100" height="50"></td></tr></table>')
        self.render(html, {'https://cdn.public.test/x.png': data(200, 100, self.BLUE), 'https://cdn.public.test/y.png': data(5, 5, self.GREEN)})
        self.assert_color(50, 25, self.BLUE)
        self.assert_color(50, 75, self.GREEN)

    def test_trackers_and_failures_are_counted_not_listed(self):
        html = '<img src="https://cdn.public.test/a.png"><img src="https://cdn.public.test/b.png" alt="gone">'
        got = self.render(html, {'https://cdn.public.test/a.png': 'tracker', 'https://cdn.public.test/b.png': 'failed'})
        self.assertEqual(got, ([], 1, 1))

    def test_names_in_the_mail_cannot_break_the_preparation(self):
        html = ('<img name="createElement"><img name="querySelectorAll"><form><input name="parentElement">'
                '<input name="getAttribute"><input name="style"><img src="https://cdn.public.test/a.png" alt="a"></form>'
                '<p><img src="https://cdn.public.test/b.png" alt="b"></p>')
        images, _, _ = self.render(html)
        self.assertIn('https://cdn.public.test/b.png', images)

    def test_only_raster_data_is_taken(self):
        for value in ('data:image/svg+xml;base64,AAAA', 'data:text/html;base64,AAAA', 'https://a.example/x.png',
                      'data:image/png;base64,AAAA") url("x'):
            stdin = b'<p>x</p>\0https://cdn.public.test/a.png\t' + value.encode() + b'\n'
            self.assertNotEqual(subprocess.run([READER, *ORIGINAL], input=stdin, capture_output=True, timeout=40).returncode, 0, value)


if __name__ == '__main__':
    unittest.main()
