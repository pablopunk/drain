#!/usr/bin/env python3
"""Serve DIR/download/VERSION/* the way GitHub serves a repository's releases, for tests.

    serve-releases.py DIR VERSION PORT
"""
import functools
import http.server
import sys

directory, version, port = sys.argv[1], sys.argv[2], int(sys.argv[3])


class Releases(http.server.SimpleHTTPRequestHandler):
    def send_head(self):
        if self.path == '/latest':
            self.send_response(302)
            self.send_header('Location', f'/tag/{version}')
            self.end_headers()
            return None
        if self.path.startswith('/tag/'):
            self.send_response(200)
            self.send_header('Content-Length', '0')
            self.end_headers()
            return None
        return super().send_head()


http.server.ThreadingHTTPServer(('127.0.0.1', port), functools.partial(Releases, directory=directory)).serve_forever()
