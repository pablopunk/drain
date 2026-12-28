#!/bin/sh
# Build the Linux release archive for this machine's architecture, inside Debian 12 so it runs
# on glibc 2.36 and newer. Checks and tests run first, in the same container.
#   packaging/build-linux.sh OUT     -> OUT/drain-linux-{x86_64,arm64}.tar.gz
# DRAIN_GOOGLE_CLIENT_ID and _SECRET, when set, are built in. DRAIN_DOCKER names the container
# tool (default: docker). DRAIN_WGPU_DIR, when set, keeps wgpu-native between builds.
set -eu
out=${1:?usage: build-linux.sh OUT}
repo=$(cd "$(dirname "$0")/.." && pwd)
image=docker.io/library/debian:bookworm@sha256:b67460dbc208490b4a9bc304fbf64bdbba683ac535343686e2fe5639eeffd9e6
mkdir -p "$out"
out=$(cd "$out" && pwd)
if [ -n "${DRAIN_WGPU_DIR:-}" ]; then
  mkdir -p "$DRAIN_WGPU_DIR"
  wgpu=$(cd "$DRAIN_WGPU_DIR" && pwd)
else
  wgpu=$(mktemp -d)
  trap 'rm -rf "$wgpu"' EXIT
fi
if [ ! -e "$wgpu/complete" ]; then
  "$repo/packaging/get-wgpu.sh" "$wgpu"
  touch "$wgpu/complete"
fi
"${DRAIN_DOCKER:-docker}" run --rm \
  -e DRAIN_GOOGLE_CLIENT_ID -e DRAIN_GOOGLE_CLIENT_SECRET \
  -v "$repo:/source:ro" -v "$wgpu:/wgpu:ro" -v "$out:/out" \
  "$image" sh /source/packaging/in-debian.sh
