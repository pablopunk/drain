#!/bin/sh
# Run inside a clean Debian or Ubuntu container: install the built archive with install.sh from
# a release server on this machine, check it starts, and take screenshots of `drain --fake`.
# Nothing of Blood or wgpu-native is installed. Mounts: /source (the checkout), /out (holding
# the archive; screenshots go there).
set -eu
export DEBIAN_FRONTEND=noninteractive
case $(uname -m) in x86_64) target=linux-x86_64 ;; aarch64) target=linux-arm64 ;; esac
. /etc/os-release
name=$ID-$VERSION_ID

apt-get update -qq
# What drain needs to run, plus the tools this check uses (a headless compositor and software
# Vulkan to draw with).
apt-get install -qq -y --no-install-recommends ca-certificates curl \
  libwayland-client0 libxkbcommon0 libxcb1 libxcb-randr0 libharfbuzz0b libfontconfig1 libfreetype6 libvulkan1 \
  mesa-vulkan-drivers fonts-dejavu-core python3 sway grim wtype >/dev/null

version=$(cat /source/VERSION)
mkdir -p "/tmp/releases/download/$version" /tmp/shots
cp "/out/drain-$target.tar.gz" "/tmp/releases/download/$version/"
(cd "/tmp/releases/download/$version" && sha256sum drain-*.tar.gz >SHA256SUMS)
python3 -I /source/packaging/serve-releases.py /tmp/releases "$version" 8765 >/tmp/server.log 2>&1 &
sleep 1

# As an ordinary user: the installer never needs root, and sway refuses to run as it.
useradd --create-home tester
chmod 777 /tmp/shots
as_tester() { su tester -c "cd && DRAIN_RELEASES_URL=http://127.0.0.1:8765 $*"; }

echo "== install without WebKitGTK: it must warn and still install"
as_tester sh /source/install.sh 2>&1 | tee /tmp/install.log
grep -q 'HTML mail will show as plain text' /tmp/install.log

echo "== install again with WebKitGTK"
apt-get install -qq -y --no-install-recommends libwebkitgtk-6.0-4 bubblewrap xdg-dbus-proxy >/dev/null
as_tester sh /source/install.sh 2>&1 | tee /tmp/install.log
! grep -q 'plain text' /tmp/install.log
as_tester .local/bin/drain --version | tee "/out/version-$target.txt"
as_tester ldd .local/lib/drain/current/drain | grep wgpu

# Mesa 22's software renderer on arm64 has no 16-bit floats, which Blood's `ui` shaders need,
# so there is nothing to look at there. Real GPUs aren't affected.
if [ "$name-$target" = debian-12-linux-arm64 ]; then
  echo "== ok on $name $target (installed; no window check with this software renderer)"
  exit 0
fi

echo "== start drain --fake in a headless compositor"
cat >/tmp/session.sh <<'SESSION'
set -eu
cd
export XDG_RUNTIME_DIR=/tmp/run-$(id -u) WLR_BACKENDS=headless WLR_LIBINPUT_NO_DEVICES=1 WLR_RENDERER=pixman
mkdir -m 700 -p "$XDG_RUNTIME_DIR"
printf 'output * resolution 1100x800\ndefault_border none\n' >/tmp/sway.cfg
sway --unsupported-gpu -c /tmp/sway.cfg >/tmp/sway.log 2>&1 &
sway=$!
trap 'kill $sway 2>/dev/null || true' EXIT
sleep 3
export WAYLAND_DISPLAY=wayland-1
# The installed reader, on its own: a failure here would only show as plain text in the window.
printf '<p>hello</p>' | .local/lib/drain/current/drain-html-reader original dark 'rgb(0,0,0)' 'rgb(1,1,1)' 'rgb(2,2,2)' 'rgb(3,3,3)' 2>/tmp/reader.log |
  grep -q '^drain-reader 2$' || { cat /tmp/reader.log; echo "the HTML reader failed"; exit 1; }

# The number of different pixel values on screen: a window that drew nothing has one.
colors() { grim -t ppm - | python3 -I -c 'import sys; d = sys.stdin.buffer.read().split(b"\n", 3)[3]; print(len({d[i:i+3] for i in range(0, len(d), 3)}))'; }

.local/bin/drain --fake >/tmp/drain.log 2>&1 &
drain=$!
for _ in $(seq 30); do sleep 2; [ "$(colors)" -gt 20 ] && break; done
sleep 3
kill -0 "$drain" && [ "$(colors)" -gt 20 ] || { echo "nothing was drawn"; cat /tmp/drain.log /tmp/sway.log; exit 1; }
grim /tmp/shots/inbox.png
# Open the first mail, which is HTML: the installed reader draws it. A key sent to a compositor
# that has just met its first keyboard can be lost, so try again.
before=$(grim -t ppm - | sha256sum)
for _ in 1 2 3; do
  wtype -s 500 -k Return
  sleep 8
  [ "$(grim -t ppm - | sha256sum)" = "$before" ] || break
done
kill -0 "$drain" || { cat /tmp/drain.log; exit 1; }
[ "$(grim -t ppm - | sha256sum)" != "$before" ] || { echo "the mail did not open"; cat /tmp/drain.log; exit 1; }
grim /tmp/shots/mail.png
echo "== drain log"
cat /tmp/drain.log
kill "$drain"

echo "== a normal start installs a newer release in the background"
mkdir -p /tmp/next/releases/download/v99.0.0 /tmp/next/files
tar -xzf /out/drain-$TARGET.tar.gz -C /tmp/next/files
echo v99.0.0 >/tmp/next/files/drain/VERSION
tar -C /tmp/next/files -czf /tmp/next/releases/download/v99.0.0/drain-$TARGET.tar.gz drain
(cd /tmp/next/releases/download/v99.0.0 && sha256sum drain-*.tar.gz >SHA256SUMS)
python3 -I /source/packaging/serve-releases.py /tmp/next/releases v99.0.0 8766 >/tmp/server2.log 2>&1 &
server=$!
sleep 1
# No account is signed in, so this stays on the sign-in screen and talks to no one else.
DRAIN_RELEASES_URL=http://127.0.0.1:8766 .local/bin/drain >/tmp/drain2.log 2>&1 &
drain=$!
for _ in $(seq 60); do
  [ "$(cat .local/lib/drain/current/VERSION)" != v99.0.0 ] || break
  sleep 1
done
kill "$drain" "$server" 2>/dev/null || true
[ "$(cat .local/lib/drain/current/VERSION)" = v99.0.0 ] || {
  echo "drain did not update itself"; cat .cache/drain/update.log /tmp/drain2.log /tmp/server2.log; exit 1; }
echo "updated to $(cat .local/lib/drain/current/VERSION)"
SESSION
su tester -c "TARGET=$target sh /tmp/session.sh"
cp /tmp/shots/inbox.png "/out/$name-$target-inbox.png"
cp /tmp/shots/mail.png "/out/$name-$target-mail.png"
echo "== ok on $name $target"
