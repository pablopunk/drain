#!/bin/sh
# The part of packaging/build-linux.sh that runs inside the container: /source (read only) is
# the checkout, /wgpu the wgpu-native to bundle, /out where the archive goes.
set -eu
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -qq -y --no-install-recommends ca-certificates curl git gcc libc6-dev pkg-config binutils \
  libwayland-dev libxkbcommon-dev libxcb1-dev libxcb-randr0-dev libharfbuzz-dev libfontconfig-dev \
  libfreetype-dev libwebkitgtk-6.0-dev >/dev/null
# `ui` needs Clang 19; Debian 12 has 16.
install -d /etc/apt/keyrings
curl -fsSL --retry 3 -o /etc/apt/keyrings/llvm.asc https://apt.llvm.org/llvm-snapshot.gpg.key
echo "deb [signed-by=/etc/apt/keyrings/llvm.asc] http://apt.llvm.org/bookworm/ llvm-toolchain-bookworm-19 main" >/etc/apt/sources.list.d/llvm.list
apt-get update -qq
apt-get install -qq -y --no-install-recommends clang-19 >/dev/null

/source/packaging/get-blood.sh /opt/blood
export PATH="/opt/blood:$PATH" BLOOD_CC=clang-19
# Run on any processor of the architecture, not only the newest.
export BLOOD_CPU=generic

cp -a /source /build
cd /build
blood pkg fetch
blood check
blood lint
# A busy runner can take longer than the usual 30 seconds over the largest tests.
BLOOD_TEST_TIMEOUT_MS=180000 blood test

# Only now: the tests refuse a tree that carries a client.
bin/embed-client
# Blood takes headers only from where the compiler looks on its own.
cp -r /wgpu/include/webgpu /usr/local/include/
cp /wgpu/lib/libwgpu_native.so /usr/local/lib/
# Objects compiled above without the wgpu headers must not be reused.
rm -rf "${XDG_CACHE_HOME:-$HOME/.cache}/blood/objs"
DRAIN_CLANG=clang-19 DRAIN_WGPU_LIB=/wgpu/lib/libwgpu_native.so bin/package /tmp/package

program=/tmp/package/drain/drain
# A build that silently left the renderer or the bundled path out must not ship.
readelf -d "$program" | grep -q 'NEEDED.*libwgpu_native.so'
readelf -d "$program" | grep -q 'R.*PATH.*\$ORIGIN/lib'
"$program" --version

case $(uname -m) in x86_64) target=linux-x86_64 ;; aarch64) target=linux-arm64 ;; esac
tar -C /tmp/package --owner=0 --group=0 -czf "/out/drain-$target.tar.gz" drain
# The archive belongs to whoever owns the output directory.
chown --reference=/out "/out/drain-$target.tar.gz"
