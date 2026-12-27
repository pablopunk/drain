#!/bin/sh
# On a Mac: install the built archive with install.sh from a release server on this machine,
# exercise the keychain calls and Gatekeeper's verdict, start `drain --fake` and take
# screenshots. Meant for a throwaway CI runner: it uses a HOME of its own but the real desktop.
#   packaging/verify-macos.sh DIST
set -eu
dist=$(cd "$1" && pwd)
repo=$(cd "$(dirname "$0")/.." && pwd)
version=$(cat "$repo/VERSION")
work=$(mktemp -d)
mkdir -p "$work/releases/download/$version" "$work/home"
cp "$dist/drain-macos-arm64.tar.gz" "$work/releases/download/$version/"
(cd "$work/releases/download/$version" && shasum -a 256 drain-macos-arm64.tar.gz >SHA256SUMS)
python3 -I "$repo/packaging/serve-releases.py" "$work/releases" "$version" 8765 >"$work/server.log" 2>&1 &
server=$!
trap 'kill $server 2>/dev/null || true' EXIT
sleep 1

echo "== install"
HOME="$work/home" DRAIN_RELEASES_URL=http://127.0.0.1:8765 sh "$repo/install.sh"
app=$work/home/Applications/drain.app
"$work/home/.local/bin/drain" --version | tee "$dist/version-macos-arm64.txt"
codesign --verify --strict --deep --verbose=2 "$app"
codesign -dv "$app" 2>&1 | grep -E 'Signature|Identifier|TeamIdentifier' || true
echo "== quarantine attribute after a curl install (none expected)"
xattr -r "$app" || true
echo "== Gatekeeper's verdict, as for a copy downloaded with a browser"
spctl --assess --type execute -v "$app" 2>&1 || true

echo "== start drain --fake"
HOME="$work/home" "$work/home/.local/bin/drain" --fake >"$work/drain.log" 2>&1 &
drain=$!
sleep 10
kill -0 "$drain" || { cat "$work/drain.log"; exit 1; }
screencapture -x "$dist/macos-arm64-inbox.png"
# Open the first mail, which is HTML. Sending keys needs a permission CI runners usually grant.
if osascript -e 'tell application "System Events" to set frontmost of (first process whose unix id is '"$drain"') to true' \
  -e 'delay 1' -e 'tell application "System Events" to key code 36'; then
  sleep 10
  screencapture -x "$dist/macos-arm64-mail.png"
else
  echo "could not send keys; no screenshot of an open mail"
fi
kill -0 "$drain" || { cat "$work/drain.log"; exit 1; }
echo "== drain log"
cat "$work/drain.log"
kill "$drain"

echo "== a normal start installs a newer release in the background"
mkdir -p "$work/next/releases/download/v99.0.0" "$work/next/files"
tar -xzf "$dist/drain-macos-arm64.tar.gz" -C "$work/next/files"
echo v99.0.0 >"$work/next/files/drain.app/Contents/Resources/VERSION"
COPYFILE_DISABLE=1 tar -C "$work/next/files" -czf "$work/next/releases/download/v99.0.0/drain-macos-arm64.tar.gz" drain.app
(cd "$work/next/releases/download/v99.0.0" && shasum -a 256 drain-macos-arm64.tar.gz >SHA256SUMS)
python3 -I "$repo/packaging/serve-releases.py" "$work/next/releases" v99.0.0 8766 >"$work/server2.log" 2>&1 &
server2=$!
sleep 1
# No account is signed in, so this stays on the sign-in screen and talks to no one else.
HOME="$work/home" DRAIN_RELEASES_URL=http://127.0.0.1:8766 "$work/home/.local/bin/drain" >"$work/drain2.log" 2>&1 &
drain=$!
for _ in $(seq 60); do
  [ "$(cat "$app/Contents/Resources/VERSION")" != v99.0.0 ] || break
  sleep 1
done
[ "$(cat "$app/Contents/Resources/VERSION")" = v99.0.0 ] || {
  echo "drain did not update itself"; cat "$work/home/.cache/drain/update.log" "$work/drain2.log" "$work/server2.log"; exit 1; }
echo "updated to v99.0.0"

echo "== restart into the installed version"
# The window reads the installed version every few seconds.
sleep 8
screencapture -x "$dist/macos-arm64-sign-in.png"
running() { pgrep -f 'drain\.app/Contents/MacOS/drain$' || true; }
echo "running: $(running)"
if osascript -e 'tell application "System Events" to set frontmost of (first process whose unix id is '"$drain"') to true' \
  -e 'delay 1' -e 'tell application "System Events" to keystroke ":"' -e 'delay 1' \
  -e 'tell application "System Events" to keystroke "restart"' -e 'delay 1' \
  -e 'tell application "System Events" to key code 36'; then
  sleep 8
  screencapture -x "$dist/macos-arm64-restarted.png"
  now=$(running)
  echo "running: $now"
  if kill -0 "$drain" 2>/dev/null || [ -z "$now" ]; then
    echo "drain did not restart"; cat "$work/drain2.log"; exit 1
  fi
  echo "restarted: process $drain is gone, $now runs $app"
  kill $now
else
  echo "could not send keys; the restart was not checked"
  kill "$drain"
fi
kill "$server2" 2>/dev/null || true
