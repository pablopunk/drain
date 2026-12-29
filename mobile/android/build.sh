#!/bin/sh
# Builds drain's Android proof of concept into an APK, and with `--run` installs and launches it.
# Blood lets a package compile only files inside itself, so the build stages one: the mobile
# sources, the drain modules they share, and ui.android's C host (anomalyco/blood#5894).
set -eu
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)
out=${DRAIN_ANDROID_BUILD:-${XDG_CACHE_HOME:-$HOME/.cache}/drain-android}
sdk=${ANDROID_HOME:-$HOME/Android/Sdk}
ndk=${ANDROID_NDK_HOME:-$(ls -d "$sdk"/ndk/* | tail -1)}
bt=$(ls -d "$sdk"/build-tools/* | tail -1)
jar=$(ls -d "$sdk"/platforms/android-*/android.jar | tail -1)
blood=${BLOOD:-$HOME/.blood/bin/blood}
if ! javac -version >/dev/null 2>&1; then
    PATH="$(mise where java@temurin-21.0.13.1+2.0.LTS)/bin:$PATH"
fi
pkg=$out/pkg
apk=$out/drain.apk

rm -rf "$out/apk"
mkdir -p "$out/apk/classes" "$out/apk/lib/arm64-v8a"

sh "$repo/mobile/stage.sh" android "$pkg"
# The desktop's built-in Google client, if the checkout has one.
cp "$repo/builtin_client.blood" "$pkg/"
mkdir -p "$pkg/android" "$pkg/mac" "$pkg/jni"
cp "$here/jni/drain_jni.c" "$pkg/jni/"
(cd "$pkg" && "$blood" pkg lock >/dev/null)

dep() { # the fetched source of one locked dependency
    hash=$(sed -n "/name: \"$1\"\$/,/}/s/.*hash: \"blake3:\(.*\)\"/\1/p" "$pkg/package.lock")
    echo "${XDG_CACHE_HOME:-$HOME/.cache}/blood/v1/pkgs/$hash"
}
ui=$(dep ui)
android=$(dep ui.android)
cp "$android/AndroidApp.h" "$pkg/android/"
cp -r "$android/host" "$pkg/android/"
cp "$ui/ui_host_abi.h" "$ui/ui_host_abi_gen.h" "$ui/ui_clips.h" "$ui/ui_icons.h" "$pkg/"
cp "$ui/mac/ui_types.h" "$pkg/mac/"

(cd "$pkg" && ANDROID_NDK_HOME=$ndk "$blood" build drain.mobile --release --emit cdylib \
    --target android-arm64 -o "$out/apk/lib/arm64-v8a/libdrain.so")

# The `curl`, `secret-tool` and `xdg-open` of the app: an executable, packaged as a library so
# Android installs it where it may be run.
"$ndk"/toolchains/llvm/prebuilt/*/bin/aarch64-linux-android30-clang -O2 -Wall -Wextra -Werror -fPIE -pie \
    -Wl,-z,max-page-size=16384 -o "$out/apk/lib/arm64-v8a/libdrainshim.so" "$here/jni/shim.c" -llog

javac -nowarn -source 17 -target 17 -classpath "$jar" -d "$out/apk/classes" \
    "$android"/java/org/bloodlang/ui/*.java "$here"/java/com/pablopunk/drain/*.java
find "$out/apk/classes" -name '*.class' -print0 |
    xargs -0 "$bt/d8" --min-api 30 --lib "$jar" --output "$out/apk"
"$bt/aapt2" link -o "$out/apk/unaligned.apk" -I "$jar" --manifest "$here/AndroidManifest.xml" \
    --min-sdk-version 30 --target-sdk-version 35 --version-code 1 --version-name "$(cat "$repo/VERSION")"
(cd "$out/apk" && zip -q unaligned.apk classes.dex && zip -q unaligned.apk lib/arm64-v8a/*.so)
"$bt/zipalign" -f -P 16 4 "$out/apk/unaligned.apk" "$apk"
[ -f "$out/debug.keystore" ] || keytool -genkeypair -keystore "$out/debug.keystore" -storepass android \
    -keypass android -alias debug -keyalg RSA -keysize 2048 -validity 10000 -dname CN=drain-debug
"$bt/apksigner" sign --ks "$out/debug.keystore" --ks-pass pass:android --out "$apk" "$apk"
echo "$apk"

if [ "${1:-}" = --run ]; then
    adb=$sdk/platform-tools/adb
    "$adb" install -r "$apk"
    # The desktop's Google client, copied into the app's private files; never into the APK.
    client=$HOME/.config/drain/google-client.json
    if [ -f "$client" ]; then
        "$adb" shell "run-as com.pablopunk.drain sh -c 'umask 077 && mkdir -p files/.config/drain && cat > files/.config/drain/google-client.json'" <"$client"
    fi
    "$adb" shell am force-stop com.pablopunk.drain
    "$adb" shell am start -n com.pablopunk.drain/.MainActivity
fi
