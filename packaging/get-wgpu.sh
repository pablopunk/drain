#!/bin/sh
# Put wgpu-native for this Linux machine in DIR: include/ and lib/libwgpu_native.so.
#   packaging/get-wgpu.sh DIR
#
# x86_64 is the official build. arm64 is built from the same source with one change: it doesn't
# hide adapters whose driver reports no conformance, as Mesa's does on Apple silicon (Asahi).
# DRAIN_DOCKER names the container tool (default: docker).
set -eu
out=${1:?usage: get-wgpu.sh DIR}
here=$(cd "$(dirname "$0")" && pwd)
version=v29.0.1.1
commit=6aed50955d934ac36049ba8d002034841633ae02
rust=docker.io/library/rust:1.93-bookworm@sha256:7c4ae649a84014c467d79319bbf17ce2632ae8b8be123ac2fb2ea5be46823f31
arch=$(uname -m)
case $arch in
  x86_64) want=95a4d90c071005a98d03eab348beaa6b07e16eb00d1dcdb9f8348f75eb97ec5a ;;
  aarch64) want=015fcdf1dbae82e614a783cc38017e5399ae0927a889fe9b69c9b664bc61b47a ;;
  *) echo "no wgpu-native for $arch" >&2; exit 1 ;;
esac
zip=wgpu-linux-$arch-release.zip
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
curl -fsSL --retry 3 -o "$tmp/$zip" "https://github.com/gfx-rs/wgpu-native/releases/download/$version/$zip"
got=$(sha256sum "$tmp/$zip" | cut -d' ' -f1)
[ "$got" = "$want" ] || { echo "$zip doesn't match its pinned SHA-256" >&2; exit 1; }
mkdir -p "$out"
out=$(cd "$out" && pwd)
python3 -I -m zipfile -e "$tmp/$zip" "$out"

[ "$arch" = aarch64 ] || exit 0
git clone --quiet --depth 1 --branch "$version" --recurse-submodules --shallow-submodules \
  https://github.com/gfx-rs/wgpu-native "$tmp/source"
[ "$(git -C "$tmp/source" rev-parse HEAD)" = "$commit" ] || { echo "$version is no longer $commit" >&2; exit 1; }
git -C "$tmp/source" apply "$here/wgpu-noncompliant.patch"
"${DRAIN_DOCKER:-docker}" run --rm -v "$tmp/source:/source" -w /source "$rust" sh -ec '
  apt-get update -qq && apt-get install -qq -y libclang-dev >/dev/null
  cargo build --release --locked
  chmod -R a+rwX target'
cp "$tmp/source/target/release/libwgpu_native.so" "$out/lib/libwgpu_native.so"
