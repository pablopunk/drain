#!/bin/sh
# Puts together the package a phone app is built from, since Blood compiles only files inside a
# package: every drain module but the desktop's entry and its seams, the phone screens, and the
# platform's own files, which take the seams' place where they share a name.
#   mobile/stage.sh ios|android OUT
set -eu
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/.." && pwd)
platform=$1 pkg=$2
rm -rf "$pkg"
mkdir -p "$pkg/shared"
for f in "$repo"/*.blood; do
    case ${f##*/} in
        *_tests.blood | main.blood | package.blood | builtin_client.blood) ;;
        *) cp "$f" "$pkg/" ;;
    esac
done
cp "$here/$platform"/*.blood "$pkg/"
cp "$here"/shared/*.blood "$pkg/shared/"
# What the bars and screens around the list show is the same on both phones.
[ "$platform" = ios ] || cp "$here/ios/chrome.blood" "$pkg/"
# The lock pins the same Blood packages as the desktop's.
cp "$repo/package.lock" "$pkg/"
