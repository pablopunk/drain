#!/bin/sh
# Builds drain's Android app into an APK, and with `--run` installs and launches it.
#   mobile/android/build.sh [--release] [--run] [--client]
# The plain build is debuggable and can be driven with made-up data (debug/'s Testing); --release
# is neither. --client copies the desktop's Google client (DRAIN_ANDROID_CLIENT, else
# ~/.config/drain/google-client.json) into the app's private files on the device, which needs a
# debug build. DRAIN_ANDROID_BUILD is where the build keeps its things, ANDROID_SERIAL the device.
# DRAIN_ANDROID_ID gives the app another id, to install it beside one whose data must stay.
# The libraries in deps.txt are fetched once and checked against their hashes.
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

variant=debug run= client=
id=${DRAIN_ANDROID_ID:-com.pablopunk.drain}
for arg in "$@"; do
    case $arg in
        --release) variant=release ;;
        --run) run=1 ;;
        --client) client=1 run=1 ;;
        *) echo "unknown option $arg" >&2; exit 2 ;;
    esac
done
[ -z "$client" ] || [ $variant = debug ] || { echo "--client needs a debug build" >&2; exit 2; }
pkg=$out/pkg
work=$out/$variant
apk=$out/drain.apk
[ $variant = debug ] || apk=$out/drain-release.apk

# The libraries, fetched once each and checked.
deps=$out/deps
mkdir -p "$deps"
libs=
while read -r sum url; do
    case $sum in '' | '#'*) continue ;; esac
    file=$deps/${url##*/}
    [ -f "$file" ] && echo "$sum  $file" | sha256sum -c --status ||
        curl -fsSL --retry 3 -o "$file" "$url"
    echo "$sum  $file" | sha256sum -c --status || { echo "wrong hash for $url" >&2; rm -f "$file"; exit 1; }
    libs="$libs $file"
done <"$here/deps.txt"

rm -rf "$work"
mkdir -p "$work/apk/lib/arm64-v8a" "$work/classes" "$work/gen" "$work/res" "$work/aar" "$work/jars" "$work/dex"

# Each library's classes, and resources with the package their R class goes in.
packages=
compiled=
for file in $libs; do
    name=${file##*/}
    case $name in
        *.jar) cp "$file" "$work/jars/$name" ;;
        *.aar)
            dir=$work/aar/${name%.aar}
            mkdir -p "$dir"
            unzip -q "$file" -d "$dir"
            [ ! -f "$dir/classes.jar" ] || cp "$dir/classes.jar" "$work/jars/${name%.aar}.jar"
            if [ -d "$dir/res" ] && [ -n "$(ls "$dir/res")" ]; then
                "$bt/aapt2" compile --dir "$dir/res" -o "$work/res/${name%.aar}.zip"
                compiled="$compiled -R $work/res/${name%.aar}.zip"
                package=$(sed -n 's/.*package="\([^"]*\)".*/\1/p' "$dir/AndroidManifest.xml" | head -1)
                packages="$packages --extra-packages $package"
            fi
            ;;
    esac
done
# The icon is the desktop's art, as already exported for Android.
mkdir -p "$work/own"
cp -R "$here/res/." "$work/own/"
cp -R "$repo/assets/crimson-mail/android/." "$work/own/"
"$bt/aapt2" compile --dir "$work/own" -o "$work/res/drain.zip"

manifest=$work/AndroidManifest.xml
cp "$here/AndroidManifest.xml" "$manifest"
sed -i "s/com\.pablopunk\.drain\.files/$id.files/" "$manifest"
[ $variant = release ] || sed -i 's/<application /<application android:debuggable="true" /' "$manifest"
"$bt/aapt2" link -o "$work/apk/unaligned.apk" -I "$jar" --manifest "$manifest" --java "$work/gen" \
    --auto-add-overlay $compiled -R "$work/res/drain.zip" $packages \
    --rename-manifest-package "$id" --min-sdk-version 30 --target-sdk-version 35 --version-code 1 --version-name "$(cat "$repo/VERSION")"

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

lib=$work/apk/lib/arm64-v8a
(cd "$pkg" && ANDROID_NDK_HOME=$ndk "$blood" build drain.mobile --release --emit cdylib \
    --target android-arm64 -o "$lib/libdrain.so")
# The reader shares the desktop's rules for which images are fetched.
"$ndk"/toolchains/llvm/prebuilt/*/bin/aarch64-linux-android30-clang -O2 -Wall -Werror -shared -fPIC \
    -Wl,-z,max-page-size=16384 -I "$repo/tools" -o "$lib/libdrainimages.so" "$here/jni/images.c"

javac -nowarn -source 17 -target 17 -classpath "$jar:$(ls "$work"/jars/*.jar | tr '\n' ':')" -d "$work/classes" \
    "$android"/java/org/bloodlang/ui/*.java "$here"/java/com/pablopunk/drain/*.java \
    "$here/$variant"/com/pablopunk/drain/*.java $(find "$work/gen" -name '*.java')
(cd "$work/classes" && zip -qr "$work/jars/zz-drain.jar" .)
"$bt/d8" --$variant --min-api 30 --lib "$jar" --output "$work/dex" "$work"/jars/*.jar
(cd "$work/dex" && zip -q "$work/apk/unaligned.apk" classes*.dex)
(cd "$work/apk" && zip -q unaligned.apk lib/arm64-v8a/*.so)
"$bt/zipalign" -f -P 16 4 "$work/apk/unaligned.apk" "$apk"
[ -f "$out/debug.keystore" ] || keytool -genkeypair -keystore "$out/debug.keystore" -storepass android \
    -keypass android -alias debug -keyalg RSA -keysize 2048 -validity 10000 -dname CN=drain-debug
"$bt/apksigner" sign --ks "$out/debug.keystore" --ks-pass pass:android --out "$apk" "$apk"
echo "$apk"

if [ -n "$run" ]; then
    adb=$sdk/platform-tools/adb
    "$adb" install -r "$apk"
    if [ -n "$client" ]; then
        # Copied into the app's private files; never into the APK.
        "$adb" shell "run-as $id sh -c 'umask 077 && mkdir -p files/.config/drain && cat > files/.config/drain/google-client.json'" \
            <"${DRAIN_ANDROID_CLIENT:-$HOME/.config/drain/google-client.json}"
    fi
    "$adb" shell am force-stop "$id"
    "$adb" shell am start -n "$id/com.pablopunk.drain.MainActivity"
fi
