#!/bin/sh
# Put the pinned Blood toolchain for this machine in DIR, checked against its SHA-256.
#   packaging/get-blood.sh DIR
set -eu
dir=${1:?usage: get-blood.sh DIR}
version=0.0.24
case "$(uname -s) $(uname -m)" in
  "Linux x86_64") host=linux-x86_64; want=e17a873659d8efbc8b772a50fdfda5d4caa34918f03d69b7bbc519028aceda94 ;;
  "Linux aarch64") host=linux-arm64; want=668b100fa33ad18a6ecd06977bf758c0c24eccdcdf2ea8f813d37d83c7f483d9 ;;
  "Darwin arm64") host=macos-arm64; want=092cfc0b1a1b47b59e237d0ccf419a0c39ccc57e2f88b348fea947490574fac7 ;;
  *) echo "no Blood $version for $(uname -sm)" >&2; exit 1 ;;
esac
archive=blood-$version-$host.tar.gz
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
curl -fsSL --retry 3 -o "$tmp/$archive" "https://github.com/anomalyco/blood/releases/download/v$version/$archive"
if command -v sha256sum >/dev/null 2>&1; then got=$(sha256sum "$tmp/$archive" | cut -d' ' -f1)
else got=$(shasum -a 256 "$tmp/$archive" | cut -d' ' -f1); fi
[ "$got" = "$want" ] || { echo "$archive doesn't match its pinned SHA-256" >&2; exit 1; }
mkdir -p "$dir"
tar -xzf "$tmp/$archive" -C "$dir"
"$dir/blood" --version
