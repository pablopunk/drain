"""install.sh, as installer and as updater, against a release server on this machine.

Every test gets its own HOME and PREFIX. The macOS flow runs here too, with `uname`, `sysctl`
and `sw_vers` standing in.
"""
import hashlib
import http.server
import importlib.machinery
import importlib.util
import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tarfile
import tempfile
import threading
import unittest
from unittest import mock

REPO = Path(__file__).resolve().parents[1]
INSTALL = REPO / 'install.sh'
# The updater v0.0.3 installed: what brings those copies to the next release.
OLD_INSTALL = REPO / 'tests/fixtures/install-v0.0.3.sh'
LINUX = sys.platform == 'linux'
MACHINE = {'x86_64': 'x86_64', 'amd64': 'x86_64', 'aarch64': 'arm64', 'arm64': 'arm64'}[os.uname().machine]
TARGET = f'linux-{MACHINE}' if LINUX else 'macos-arm64'


def script(text):
    return f'#!/bin/sh\n{text}\n'


def program(version, starts=True):
    return script(f'echo "drain {version}"' if starts else 'exit 1')


def archive(files, extra=()):
    """A tar.gz of {name: text}, every file executable; `extra` adds raw members."""
    out = io.BytesIO()
    with tarfile.open(fileobj=out, mode='w:gz') as tar:
        for name, text in files.items():
            data = text.encode()
            info = tarfile.TarInfo(name)
            info.size, info.mode = len(data), 0o755
            tar.addfile(info, io.BytesIO(data))
        for info in extra:
            tar.addfile(info, io.BytesIO(b'x' * info.size))
    return out.getvalue()


def linux_package(version, starts=True, extra=(), updater=INSTALL):
    return archive({
        'drain/drain': program(version, starts),
        'drain/drain-html-reader': script(f'echo reader {version}'),
        'drain/drain-update.sh': updater.read_text(),
        'drain/drain.desktop': (REPO / 'share/drain.desktop').read_text(),
        'drain/drain.svg': '<svg/>',
        'drain/VERSION': version + '\n',
    }, extra)


def mac_package(version, starts=True, updater=INSTALL):
    return archive({
        'drain.app/Contents/Info.plist': (REPO / 'share/Info.plist').read_text(),
        'drain.app/Contents/MacOS/drain': program(version, starts),
        'drain.app/Contents/MacOS/drain-html-reader': script('exit 0'),
        'drain.app/Contents/Resources/drain-update.sh': updater.read_text(),
        'drain.app/Contents/Resources/VERSION': version + '\n',
    })


def next_release(path, version_file):
    """The archive at `path` renumbered as v99.0.0, so an older drain takes it."""
    if not path:
        return None
    out = io.BytesIO()
    with tarfile.open(path) as old, tarfile.open(fileobj=out, mode='w:gz') as new:
        for member in old:
            data = old.extractfile(member).read() if member.isfile() else None
            if member.name.removeprefix('./') == version_file:
                data = b'v99.0.0\n'
                member.size = len(data)
            new.addfile(member, None if data is None else io.BytesIO(data))
    return out.getvalue()


class Releases:
    """GitHub's release pages, as far as the installer reads them."""

    def __init__(self):
        self.files = {}
        self.latest = None
        self.requests = []
        releases = self

        class Handler(http.server.BaseHTTPRequestHandler):
            def reply(self, body):
                releases.requests.append(self.path)
                if self.path == '/latest' and releases.latest:
                    self.send_response(302)
                    self.send_header('Location', f'/tag/{releases.latest}')
                    self.end_headers()
                    return
                data = b'' if self.path.startswith('/tag/') else releases.files.get(self.path)
                self.send_response(404 if data is None else 200)
                self.send_header('Content-Length', str(len(data or b'')))
                self.end_headers()
                if body and data:
                    self.wfile.write(data)

            def do_GET(self):
                self.reply(True)

            def do_HEAD(self):
                self.reply(False)

            def log_message(self, *_):
                pass

        self.server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), Handler)
        self.url = f'http://127.0.0.1:{self.server.server_port}'
        threading.Thread(target=self.server.serve_forever, daemon=True).start()

    def publish(self, version, data, target=TARGET, digest=None):
        name = f'drain-{target}.tar.gz'
        self.latest = version
        self.files[f'/download/{version}/{name}'] = data
        self.files[f'/download/{version}/SHA256SUMS'] = f'{digest or hashlib.sha256(data).hexdigest()}  {name}\n'.encode()

    def close(self):
        self.server.shutdown()
        self.server.server_close()


class Case(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name).resolve()
        self.home = self.root / 'home'
        self.prefix = self.home / '.local'
        self.fakes = self.root / 'fakes'
        self.fakes.mkdir(parents=True)
        self.home.mkdir()
        (self.root / 'tmp').mkdir()
        self.releases = Releases()
        self.addCleanup(self.releases.close)
        self.env = {'HOME': str(self.home), 'TMPDIR': str(self.root / 'tmp'), 'DRAIN_RELEASES_URL': self.releases.url,
                    'PATH': f'{self.fakes}:{os.environ["PATH"]}'}

    def fake(self, name, text):
        path = self.fakes / name
        path.write_text(script(text))
        path.chmod(0o755)

    def sh(self, *args, script_path=INSTALL, env=None):
        return subprocess.run(['sh', str(script_path), *args], env={**self.env, **(env or {})}, capture_output=True, text=True, timeout=60)

    def ok(self, *args, **kw):
        result = self.sh(*args, **kw)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        return result

    def run_drain(self):
        return subprocess.run([str(self.prefix / 'bin/drain'), '--version'], env=self.env, capture_output=True, text=True).stdout.strip()

    def log(self):
        path = self.home / '.cache/drain/update.log'
        return path.read_text() if path.exists() else ''

    def assert_no_leftovers(self):
        self.assertEqual(list((self.root / 'tmp').iterdir()), [])
        lib = self.prefix / 'lib/drain'
        self.assertFalse((lib / 'install.lock').exists())
        if (lib / 'releases').exists():
            self.assertEqual([p.name for p in (lib / 'releases').iterdir() if p.name.startswith('.')], [])


@unittest.skipUnless(LINUX, 'the Linux flow needs GNU mv and ldd')
class LinuxTests(Case):
    def install(self, version='v0.0.3', **kw):
        self.releases.publish(version, linux_package(version, **kw))
        return self.ok()

    def update(self, env=None):
        return self.sh('--update', script_path=self.prefix / 'lib/drain/current/drain-update.sh', env=env)

    def current(self):
        return (self.prefix / 'lib/drain/current/VERSION').read_text().strip()

    def test_install(self):
        result = self.install()
        self.assertIn('drain v0.0.3 is installed.', result.stdout)
        self.assertEqual(self.run_drain(), 'drain v0.0.3')
        self.assertIn(f'Exec={self.prefix}/bin/drain', (self.prefix / 'share/applications/drain.desktop').read_text())
        self.assertTrue((self.prefix / 'share/icons/hicolor/scalable/apps/drain.svg').is_file())
        self.assertTrue((self.prefix / 'lib/drain/current/drain-html-reader').is_file())
        self.assert_no_leftovers()

    def test_piped_into_a_shell(self):
        self.releases.publish('v0.0.3', linux_package('v0.0.3'))
        with INSTALL.open() as pipe:
            result = subprocess.run(['sh'], stdin=pipe, env=self.env, capture_output=True, text=True, timeout=60)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.run_drain(), 'drain v0.0.3')

    def test_update_swaps_and_keeps_one_previous_release(self):
        self.install('v0.0.3')
        for version in ('v0.0.4', 'v0.1.0'):
            self.releases.publish(version, linux_package(version))
            self.assertEqual(self.update().returncode, 0, self.log())
            self.assertEqual(self.current(), version)
            self.assertEqual(self.run_drain(), f'drain {version}')
        self.assertEqual(sorted(p.name.split('-')[0] for p in (self.prefix / 'lib/drain/releases').iterdir()), ['v0.0.4', 'v0.1.0'])
        self.assertEqual(self.log(), '')
        self.assert_no_leftovers()

    def test_no_downgrade_or_reinstall(self):
        self.install('v0.0.3')
        before = os.readlink(self.prefix / 'lib/drain/current')
        for version in ('v0.0.3', 'v0.0.2'):
            self.releases.publish(version, linux_package(version))
            self.releases.requests.clear()
            self.assertEqual(self.update().returncode, 0)
            self.assertEqual(os.readlink(self.prefix / 'lib/drain/current'), before)
            self.assertNotIn('download', ' '.join(self.releases.requests))

    def test_bad_releases_leave_the_old_one_in_place(self):
        self.install('v0.0.3')
        link = tarfile.TarInfo('drain/link')
        link.type, link.linkname = tarfile.SYMTYPE, '/etc/passwd'
        escape = tarfile.TarInfo('../escape')
        escape.size = 1
        cases = {
            'checksum': dict(data=linux_package('v0.0.4'), digest='0' * 64),
            'unsafe paths': dict(data=linux_package('v0.0.4', extra=[escape])),
            'links': dict(data=linux_package('v0.0.4', extra=[link])),
            "doesn't start": dict(data=linux_package('v0.0.4', starts=False)),
            'not drain v0.0.4': dict(data=linux_package('v0.0.9')),
            'archive': dict(data=b'not a tarball'),
        }
        messages = {'checksum': "doesn't match its SHA-256"}
        for name, case in cases.items():
            with self.subTest(name):
                self.releases.publish('v0.0.4', **case)
                self.assertNotEqual(self.update().returncode, 0)
                self.assertEqual(self.current(), 'v0.0.3')
                self.assertEqual(self.run_drain(), 'drain v0.0.3')
                self.assertIn('Update failed', self.log())
                self.assertIn(messages.get(name, name), self.log())
                self.assert_no_leftovers()
        self.assertFalse((self.prefix / 'lib/drain/escape').exists())

    def test_missing_libraries_are_named(self):
        self.fake('ldd', 'case $1 in */drain) echo "  libwayland-client.so.0 => not found" ;; esac')
        self.releases.publish('v0.0.3', linux_package('v0.0.3'))
        result = self.sh()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('libwayland-client.so.0', result.stderr)
        self.assertIn('apt install', result.stderr)
        self.assertFalse((self.prefix / 'bin/drain').exists())
        self.assert_no_leftovers()

    def test_a_missing_html_engine_only_warns(self):
        self.fake('ldd', 'case $1 in */drain-html-reader) echo "  libwebkitgtk-6.0.so.4 => not found" ;; esac')
        result = self.install()
        self.assertIn('libwebkitgtk-6.0.so.4', result.stderr)
        self.assertEqual(self.run_drain(), 'drain v0.0.3')

    def test_opting_out_makes_no_request(self):
        self.install()
        self.releases.publish('v0.0.4', linux_package('v0.0.4'))
        self.releases.requests.clear()
        self.assertEqual(self.update(env={'DRAIN_NO_UPDATE': '1'}).returncode, 0)
        self.assertEqual(self.update(env={'DRAIN_FAKE': '1'}).returncode, 0)
        config = self.home / '.config/drain'
        config.mkdir(parents=True)
        (config / 'no-update').touch()
        self.assertEqual(self.update().returncode, 0)
        self.assertEqual(self.releases.requests, [])
        self.assertEqual(self.current(), 'v0.0.3')

    def test_only_one_installer_at_a_time(self):
        self.install()
        lock = self.prefix / 'lib/drain/install.lock'
        lock.mkdir()
        (lock / 'pid').write_text(str(os.getpid()))
        self.releases.publish('v0.0.4', linux_package('v0.0.4'))
        self.assertEqual(self.update().returncode, 0)
        self.assertEqual(self.current(), 'v0.0.3')
        self.assertNotEqual(self.sh().returncode, 0)
        # A lock left behind by a process that is gone is taken over.
        gone = subprocess.Popen(['true'])
        gone.wait()
        (lock / 'pid').write_text(str(gone.pid))
        self.assertEqual(self.update().returncode, 0, self.log())
        self.assertEqual(self.current(), 'v0.0.4')

    def check(self, env=None):
        """A check by hand: the exit status and what the status file ends up saying."""
        status = self.home / '.cache/drain/update.status'
        status.unlink(missing_ok=True)
        result = self.sh('--update', '--status', str(status), script_path=self.prefix / 'lib/drain/current/drain-update.sh', env=env)
        self.assertEqual([p.name for p in status.parent.glob('update.status.*')], [])
        return result.returncode, status.read_text() if status.exists() else ''

    def test_status_up_to_date_and_installed(self):
        self.install()
        self.assertEqual(self.check(), (0, 'installed v0.0.3\n'))
        self.releases.publish('v0.0.4', linux_package('v0.0.4'))
        self.assertEqual(self.check(), (0, 'installed v0.0.4\n'))
        self.assertEqual(self.current(), 'v0.0.4')
        self.assert_no_leftovers()

    def test_status_names_each_step(self):
        self.install()
        self.releases.publish('v0.0.4', linux_package('v0.0.4'))
        seen = self.root / 'seen'
        self.fake('mv', f'for last; do :; done\ncase $last in *update.status) cat "$2" >>{seen} ;; esac\nexec /bin/mv "$@"')
        self.assertEqual(self.check()[0], 0)
        self.assertEqual(seen.read_text(), 'downloading v0.0.4\ninstalling v0.0.4\ninstalled v0.0.4\n')

    def test_status_failures(self):
        self.install()
        cases = {
            'checksum': dict(data=linux_package('v0.0.4'), digest='0' * 64),
            'release': dict(data=linux_package('v0.0.4', starts=False)),
            'download': dict(data=linux_package('v0.0.4')),
        }
        for reason, case in cases.items():
            with self.subTest(reason):
                self.releases.publish('v0.0.4', **case)
                if reason == 'download':
                    del self.releases.files[f'/download/v0.0.4/drain-{TARGET}.tar.gz']
                code, status = self.check()
                self.assertNotEqual(code, 0)
                self.assertEqual(status, f'failed {reason}\n')
                self.assertEqual(self.current(), 'v0.0.3')
                self.assertIn('Update failed', self.log())
                self.assert_no_leftovers()

    def test_status_offline(self):
        self.install()
        code, status = self.check(env={'DRAIN_RELEASES_URL': 'http://127.0.0.1:1'})
        self.assertNotEqual(code, 0)
        self.assertEqual(status, 'failed offline\n')

    def test_status_while_another_installer_runs(self):
        self.install()
        lock = self.prefix / 'lib/drain/install.lock'
        lock.mkdir()
        (lock / 'pid').write_text(str(os.getpid()))
        log = self.home / '.cache/drain/update.log'
        log.parent.mkdir(parents=True, exist_ok=True)
        log.write_text('Update failed:\nearlier\n')
        self.assertEqual(self.check(), (0, 'busy\n'))
        self.assertEqual(log.read_text(), 'Update failed:\nearlier\n')
        self.assertEqual([p.name for p in log.parent.glob('update.log.*')], [])

    def test_status_when_updates_are_off(self):
        self.install()
        self.releases.requests.clear()
        self.assertEqual(self.check(env={'DRAIN_NO_UPDATE': '1'}), (0, 'off\n'))
        config = self.home / '.config/drain'
        config.mkdir(parents=True)
        (config / 'no-update').touch()
        self.assertEqual(self.check(), (0, 'off\n'))
        self.assertEqual(self.releases.requests, [])

    def test_the_v003_updater_installs_a_package_from_this_tree(self):
        """The package is this tree's: DRAIN_ARCHIVE names one built by bin/package, otherwise
        it is put together from the same files."""
        self.releases.publish('v0.0.3', linux_package('v0.0.3', updater=OLD_INSTALL))
        self.ok(script_path=OLD_INSTALL)
        data = next_release(os.environ.get('DRAIN_ARCHIVE'), 'drain/VERSION') or linux_package('v99.0.0')
        self.releases.publish('v99.0.0', data)
        self.assertEqual(self.update().returncode, 0, self.log())
        self.assertEqual(self.current(), 'v99.0.0')
        self.assertEqual((self.prefix / 'lib/drain/current/drain-update.sh').read_text(), INSTALL.read_text())
        self.assertIn('drain v', self.run_drain())
        self.assert_no_leftovers()

    def test_uninstall_keeps_settings(self):
        self.install()
        (self.home / '.config/drain').mkdir(parents=True)
        self.ok('--uninstall')
        self.assertFalse((self.prefix / 'bin/drain').exists())
        self.assertFalse((self.prefix / 'lib/drain').exists())
        self.assertFalse((self.prefix / 'share/applications/drain.desktop').exists())
        self.assertTrue((self.home / '.config/drain').is_dir())

    def test_a_prefix_with_spaces_and_quotes(self):
        self.prefix = self.root / "it's a & place"
        self.env['PREFIX'] = str(self.prefix)
        self.install()
        self.assertEqual(self.run_drain(), 'drain v0.0.3')

    def test_v002_source_installs_move_to_the_prebuilt_release(self):
        """The v0.0.2 updater, unchanged, downloads this tree as its source asset and runs
        bin/install from it."""
        old = self.prefix / 'lib/drain/releases/v0.0.2-abc'
        old.mkdir(parents=True)
        (old / 'VERSION').write_text('v0.0.2\n')
        (old / 'drain').write_text(program('v0.0.2'))
        (old / 'drain').chmod(0o755)
        (self.prefix / 'lib/drain/current').symlink_to('releases/v0.0.2-abc')
        (self.prefix / 'bin').mkdir()
        (self.prefix / 'bin/drain').write_bytes((REPO / 'tests/fixtures/drain-launcher-v0.0.2').read_bytes())

        loader = importlib.machinery.SourceFileLoader('drain_v002', str(REPO / 'tests/fixtures/drain-launcher-v0.0.2'))
        updater = importlib.util.module_from_spec(importlib.util.spec_from_loader(loader.name, loader))
        sys.dont_write_bytecode = True
        loader.exec_module(updater)
        tree = subprocess.check_output(['git', 'stash', 'create'], cwd=REPO, text=True).strip() or 'HEAD'
        source = subprocess.check_output(['git', 'archive', '--format=tar.gz', tree], cwd=REPO)
        tag = (REPO / 'VERSION').read_text().strip()
        release = {'tag_name': tag, 'draft': False, 'prerelease': False, 'assets': [{
            'name': updater.ASSET, 'state': 'uploaded', 'digest': 'sha256:' + hashlib.sha256(source).hexdigest(),
            'browser_download_url': f'https://github.com/pablopunk/drain/releases/download/{tag}/{updater.ASSET}'}]}
        self.releases.publish(tag, linux_package(tag))

        fetch = lambda url, limit: json.dumps(release).encode() if url == updater.API else source
        with mock.patch.object(updater, 'fetch', side_effect=fetch), mock.patch.dict(os.environ, self.env, clear=True):
            updater.update(self.prefix)

        self.assertEqual(self.current(), tag)
        self.assertEqual(self.run_drain(), f'drain {tag}')
        self.assertTrue((self.prefix / 'bin/drain').read_text().startswith('#!/bin/sh'))
        self.assertTrue((self.prefix / 'lib/drain/current/drain-update.sh').is_file())
        self.assertTrue(old.is_dir())


class MacTests(Case):
    def setUp(self):
        super().setUp()
        if LINUX:
            self.fake('uname', 'case ${1:-} in -m) echo arm64 ;; *) echo Darwin ;; esac')
            self.fake('sysctl', 'echo 1')
            self.fake('sw_vers', 'echo 15.3')
        self.app = self.home / 'Applications/drain.app'

    def publish(self, version, **kw):
        self.releases.publish(version, mac_package(version, **kw), target='macos-arm64')

    def version(self):
        return (self.app / 'Contents/Resources/VERSION').read_text().strip()

    def update(self):
        return self.sh('--update', script_path=self.app / 'Contents/Resources/drain-update.sh')

    def test_install_update_and_uninstall(self):
        self.publish('v0.0.3')
        result = self.ok()
        self.assertIn(f'drain v0.0.3 is in {self.app}.', result.stdout)
        self.assertEqual(self.run_drain(), 'drain v0.0.3')
        self.publish('v0.0.4')
        self.assertEqual(self.update().returncode, 0, self.log())
        self.assertEqual(self.version(), 'v0.0.4')
        self.assertEqual(self.run_drain(), 'drain v0.0.4')
        kept = self.prefix / 'lib/drain/previous/drain.app/Contents/Resources/VERSION'
        self.assertEqual(kept.read_text().strip(), 'v0.0.3')
        self.assertEqual([p.name for p in self.app.parent.iterdir()], ['drain.app'])
        self.assert_no_leftovers()
        self.ok('--uninstall')
        self.assertFalse(self.app.exists())
        self.assertFalse((self.prefix / 'bin/drain').exists())

    def test_the_v003_updater_installs_an_app_from_this_tree(self):
        self.releases.publish('v0.0.3', mac_package('v0.0.3', updater=OLD_INSTALL), target='macos-arm64')
        self.ok(script_path=OLD_INSTALL)
        built = None if LINUX else next_release(os.environ.get('DRAIN_ARCHIVE'), 'drain.app/Contents/Resources/VERSION')
        self.releases.publish('v99.0.0', built or mac_package('v99.0.0'), target='macos-arm64')
        self.assertEqual(self.update().returncode, 0, self.log())
        self.assertEqual(self.version(), 'v99.0.0')
        self.assertEqual((self.app / 'Contents/Resources/drain-update.sh').read_text(), INSTALL.read_text())

    def test_status(self):
        self.publish('v0.0.3')
        self.ok()
        self.publish('v0.0.4')
        status = self.root / 'status'
        result = self.sh('--update', '--status', str(status), script_path=self.app / 'Contents/Resources/drain-update.sh')
        self.assertEqual(result.returncode, 0, self.log())
        self.assertEqual(status.read_text(), 'installed v0.0.4\n')

    def test_a_release_that_does_not_start_leaves_the_old_app(self):
        self.publish('v0.0.3')
        self.ok()
        self.publish('v0.0.4', starts=False)
        self.assertNotEqual(self.update().returncode, 0)
        self.assertEqual(self.version(), 'v0.0.3')
        self.assertIn("doesn't start", self.log())
        self.assertEqual([p.name for p in self.app.parent.iterdir()], ['drain.app'])

    def test_another_app_of_the_same_name_is_left_alone(self):
        (self.app / 'Contents').mkdir(parents=True)
        (self.app / 'Contents/Info.plist').write_text('<string>org.example.other</string>')
        self.publish('v0.0.3')
        result = self.sh()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('some other app', result.stderr)


class FixtureTests(unittest.TestCase):
    def test_the_v003_updater_is_the_released_one(self):
        released = subprocess.run(['git', 'show', 'v0.0.3:install.sh'], cwd=REPO, capture_output=True)
        if released.returncode:
            self.skipTest('this checkout has no v0.0.3 tag')
        self.assertEqual(OLD_INSTALL.read_bytes(), released.stdout)


class UnsupportedTests(Case):
    def says(self, message):
        result = self.sh()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(message, result.stderr)
        self.assertEqual(self.releases.requests, [])

    def uname(self, system, machine):
        self.fake('uname', f'case ${{1:-}} in -m) echo {machine} ;; *) echo {system} ;; esac')

    def test_windows(self):
        self.uname('MINGW64_NT-10.0', 'x86_64')
        self.says("doesn't run on Windows yet")

    def test_other_systems_and_processors(self):
        self.uname('FreeBSD', 'amd64')
        self.says('no drain build for FreeBSD')
        self.uname('Linux', 'armv7l')
        self.says('no drain build for Linux on armv7l')

    def test_intel_and_old_macs(self):
        self.uname('Darwin', 'x86_64')
        self.fake('sysctl', 'exit 1')
        self.says('Intel Macs')
        self.fake('sysctl', 'echo 1')
        self.fake('sw_vers', 'echo 14.7')
        self.says('needs macOS 15')

    def test_old_and_other_c_libraries(self):
        self.uname('Linux', 'x86_64')
        self.fake('getconf', 'echo glibc 2.35')
        self.says('needs glibc 2.36')
        self.fake('getconf', 'exit 1')
        self.says('another C library')

    def test_no_release(self):
        result = self.sh()
        self.assertNotEqual(result.returncode, 0)
        self.assertRegex(result.stderr, "couldn't reach|no published")


if __name__ == '__main__':
    unittest.main()
