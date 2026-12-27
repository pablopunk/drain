import hashlib
import importlib.machinery
import importlib.util
import io
import json
import os
import subprocess
from pathlib import Path
import tarfile
import tempfile
import time
import sys
import unittest
from unittest import mock

REPO = Path(__file__).resolve().parents[1]
loader = importlib.machinery.SourceFileLoader('drain_launcher', str(REPO / 'bin/drain-launcher'))
spec = importlib.util.spec_from_loader(loader.name, loader)
u = importlib.util.module_from_spec(spec)
loader.exec_module(u)


def archive(extra=None):
    out = io.BytesIO()
    with tarfile.open(fileobj=out, mode='w:gz') as tar:
        for path in ['bin/install', 'bin/drain-launcher', 'share/drain.desktop', 'assets/crimson-mail/source/tile.svg', 'tools/drain-html-reader.c']:
            tar.add(REPO / path, arcname=path)
        if extra:
            info = tarfile.TarInfo(extra)
            info.size = 1
            tar.addfile(info, io.BytesIO(b'x'))
    return out.getvalue()


def metadata(data, tag='v0.0.2'):
    return {'tag_name': tag, 'draft': False, 'prerelease': False, 'assets': [{'name': u.ASSET, 'state': 'uploaded', 'digest': 'sha256:' + hashlib.sha256(data).hexdigest(), 'browser_download_url': f'https://github.com/pablopunk/drain/releases/download/{tag}/{u.ASSET}'}]}


class UpdaterTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.prefix = self.root / 'prefix'
        self.old = self.prefix / 'lib/drain/releases/old'
        self.old.mkdir(parents=True)
        (self.old / 'VERSION').write_text('v0.0.1\n')
        (self.old / 'drain').write_text('old binary')
        (self.old / 'drain-html-reader').write_text('old reader')
        (self.prefix / 'lib/drain/current').symlink_to('releases/old')
        self.fakebin = self.root / 'bin'
        self.fakebin.mkdir()
        for name in ('blood', 'cc'):
            script = self.fakebin / name
            script.write_text('#!/bin/bash\nwhile (($#)); do if [[ "$1" == -o ]]; then shift; printf "new %s" "${0##*/}" > "$1"; chmod +x "$1"; exit 0; fi; shift; done\nexit 1\n')
            script.chmod(0o755)
        self.env = mock.patch.dict(os.environ, {'PATH': str(self.fakebin) + ':' + os.environ['PATH'], 'HOME': str(self.root)})
        self.env.start()
        self.addCleanup(self.env.stop)

    def run_update(self, data, release):
        def fetch(url, limit):
            return json.dumps(release).encode() if url == u.API else data
        with mock.patch.object(u, 'fetch', side_effect=fetch):
            u.update(self.prefix)

    def test_bootstrap_existing_install_and_failure(self):
        legacy = self.root / 'legacy'
        (legacy / 'bin').mkdir(parents=True)
        executable = legacy / 'bin/drain'
        executable.write_text('old standalone binary')
        env = os.environ.copy()
        env['PREFIX'] = str(legacy)
        (self.fakebin / 'blood').write_text('#!/bin/sh\nexit 1\n')
        failed = subprocess.run(['bash', str(REPO / 'bin/install')], env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        self.assertNotEqual(failed.returncode, 0)
        self.assertEqual(executable.read_text(), 'old standalone binary')
        (self.fakebin / 'blood').write_text('#!/bin/bash\nwhile (($#)); do if [[ "$1" == -o ]]; then shift; echo binary > "$1"; chmod +x "$1"; exit 0; fi; shift; done\nexit 1\n')
        subprocess.run(['bash', str(REPO / 'bin/install')], env=env, check=True, stdout=subprocess.DEVNULL)
        self.assertTrue(executable.read_text().startswith('#!/usr/bin/env python3'))
        self.assertEqual((legacy / 'lib/drain/current/VERSION').read_text().strip(), 'v0.0.2')

    def test_normal_launch_installs_in_background(self):
        data = archive()
        fixture = self.root / 'fixture'
        fixture.mkdir()
        (fixture / 'asset').write_bytes(data)
        (fixture / 'metadata').write_text(json.dumps(metadata(data)))
        (fixture / 'sitecustomize.py').write_text("""import io, os, urllib.request

def open_fixture(request, timeout=None):
    path = os.environ['DRAIN_FIXTURE_METADATA'] if request.full_url.endswith('/releases/latest') else os.environ['DRAIN_FIXTURE_ASSET']
    return io.BytesIO(open(path, 'rb').read())
urllib.request.urlopen = open_fixture
""")
        launcher = self.prefix / 'bin/drain'
        launcher.parent.mkdir(parents=True, exist_ok=True)
        launcher.write_bytes((REPO / 'bin/drain-launcher').read_bytes())
        (self.old / 'drain').write_text('#!/bin/sh\necho app-started\n')
        (self.old / 'drain').chmod(0o755)
        env = os.environ.copy()
        env.update(PYTHONPATH=str(fixture), DRAIN_FIXTURE_METADATA=str(fixture / 'metadata'), DRAIN_FIXTURE_ASSET=str(fixture / 'asset'), XDG_CONFIG_HOME=str(self.root / 'config'), XDG_CACHE_HOME=str(self.root / 'cache'))
        env.pop('DRAIN_NO_UPDATE', None)
        env.pop('DRAIN_FAKE', None)
        result = subprocess.run([sys.executable, str(launcher)], env=env, capture_output=True, text=True, check=True)
        self.assertIn('app-started', result.stdout)
        deadline = time.monotonic() + 10
        current = self.prefix / 'lib/drain/current/VERSION'
        while current.read_text().strip() != 'v0.0.2' and time.monotonic() < deadline:
            time.sleep(0.05)
        self.assertEqual(current.read_text().strip(), 'v0.0.2')

    def test_strict_versions(self):
        for value in ['v1.2.3-rc.1', '1.2.3', 'v01.2.3', 'v1.2.3+build', 'v1.2']:
            self.assertIsNone(u.version(value))
        self.assertEqual(u.version('v1.20.3'), (1, 20, 3))

    def test_staged_upgrade_switches_both_programs(self):
        data = archive()
        self.run_update(data, metadata(data))
        current = self.prefix / 'lib/drain/current'
        self.assertEqual((current / 'VERSION').read_text().strip(), 'v0.0.2')
        self.assertEqual((current / 'drain').read_text(), 'new blood')
        self.assertEqual((current / 'drain-html-reader').read_text(), 'new cc')
        self.assertEqual((self.old / 'drain').read_text(), 'old binary')
        self.assertTrue((self.prefix / 'bin/drain').is_file())

    def test_no_downgrade_prerelease_or_equal(self):
        data = archive()
        for tag in ['v0.0.0', 'v0.0.1', 'v0.1.0-rc.1']:
            self.run_update(data, metadata(data, tag))
            self.assertEqual((self.prefix / 'lib/drain/current').resolve(), self.old)

    def test_bad_digest_and_unsafe_archive_do_not_replace(self):
        data = archive()
        release = metadata(data)
        release['assets'][0]['digest'] = 'sha256:' + '0' * 64
        with self.assertRaises(ValueError):
            self.run_update(data, release)
        data = archive('../escape')
        with self.assertRaises(ValueError):
            self.run_update(data, metadata(data))
        self.assertEqual((self.prefix / 'lib/drain/current').resolve(), self.old)
        self.assertFalse((self.root / 'escape').exists())

    def test_failed_build_preserves_running_install(self):
        (self.fakebin / 'blood').write_text('#!/bin/sh\nexit 1\n')
        data = archive()
        with self.assertRaises(Exception):
            self.run_update(data, metadata(data))
        self.assertEqual((self.prefix / 'lib/drain/current').resolve(), self.old)
        self.assertEqual((self.old / 'drain').read_text(), 'old binary')

    def test_opt_out_and_fake_never_spawn_updater(self):
        for args, env in [(['drain'], {'DRAIN_NO_UPDATE': '1'}), (['drain', '--fake'], {}), (['drain'], {'DRAIN_FAKE': 'true'})]:
            with mock.patch.object(sys_module(), 'argv', args), mock.patch.dict(os.environ, env, clear=True), mock.patch.object(u.subprocess, 'Popen') as spawn, mock.patch.object(u.os, 'execv'):
                u.main()
                spawn.assert_not_called()


def sys_module():
    import sys
    return sys


if __name__ == '__main__':
    unittest.main()
