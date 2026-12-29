#!/bin/sh
# Builds drain's iOS proof of concept, and with `--run` installs and launches it in a simulator.
#   mobile/ios/build.sh [--run] [--test] [--device] [--testflight]
# DRAIN_IOS_SIM picks the simulator by UDID. From another machine, DRAIN_IOS_SRC is the folder the
# repo is copied to and DRAIN_IOS_HOME (there) where the build keeps its things. DRAIN_IOS_FEED
# (there too) is a folder of pictures of the desktop's codes for one of the tests to scan.
# iOS builds need a Mac with Xcode. From another machine this copies the repo to $DRAIN_IOS_MAC
# (user@host) and runs itself there. `--device` builds the library for a real iPhone too and leaves
# the signing and installing to Xcode. `--test` drives the app's gestures in the simulator
# (`UITests`), leaving screenshots in $DRAIN_IOS_HOME/shots.
# `--testflight` archives a Release build for the iPhone and uploads it to App Store Connect. It
# signs with an API key kept on the Mac, outside the repo: the .p8 is
# ~/.appstoreconnect/private_keys/AuthKey_<id>.p8 and ~/.appstoreconnect/drain.env sets
# DRAIN_ASC_KEY_ID, DRAIN_ASC_ISSUER_ID and DRAIN_TEAM_ID.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)

if [ "$(uname -s)" != Darwin ]; then
    mac=${DRAIN_IOS_MAC:?set DRAIN_IOS_MAC=user@host, a Mac with Xcode}
    src=${DRAIN_IOS_SRC:-src/drain-ios/repo}
    ssh "$mac" "mkdir -p '$src'"
    rsync -a --delete --exclude .git "$repo/" "$mac:$src/"
    exec ssh "$mac" "DRAIN_IOS_CLIENT_ID='${DRAIN_IOS_CLIENT_ID:-}' DRAIN_IOS_HOME='${DRAIN_IOS_HOME:-}' DRAIN_IOS_SIM='${DRAIN_IOS_SIM:-}' DRAIN_IOS_FEED='${DRAIN_IOS_FEED:-}' sh '$src/mobile/ios/build.sh' $*"
fi

run= test= device= testflight=
for arg in "$@"; do
    case $arg in --run) run=1 ;; --test) run=1 test=1 ;; --device) device=1 ;; --testflight) testflight=1 ;; *) echo "unknown option $arg" >&2; exit 2 ;; esac
done

if [ -n "$testflight" ]; then
    [ -z "$run$device" ] || { echo "--testflight builds on its own" >&2; exit 2; }
    env_file=${DRAIN_ASC_ENV:-$HOME/.appstoreconnect/drain.env}
    [ ! -f "$env_file" ] || . "$env_file"
    key_id=${DRAIN_ASC_KEY_ID:?set it in $env_file}
    issuer=${DRAIN_ASC_ISSUER_ID:?set it in $env_file}
    team=${DRAIN_TEAM_ID:?set it in $env_file}
    key=$HOME/.appstoreconnect/private_keys/AuthKey_$key_id.p8
    [ -f "$key" ] || { echo "no App Store Connect key at $key" >&2; exit 1; }
fi

# Everything the build keeps, Blood's package cache included, stays under one directory.
root=${DRAIN_IOS_HOME:-$HOME/src/drain-ios}
export XDG_CACHE_HOME=$root/cache
blood=$root/blood/blood
[ -x "$blood" ] || sh "$repo/packaging/get-blood.sh" "$root/blood"
pkg=$root/build/pkg
xcode=$root/build/xcode
rm -rf "$pkg" "$xcode/App" "$xcode/UITests" "$xcode/drain.xcodeproj" "$xcode/Host" "$xcode/lib"
mkdir -p "$xcode/Host/ios" "$xcode/Host/mac"

sh "$repo/mobile/stage.sh" ios "$pkg"
# The iOS OAuth client of Google Cloud project drain-518923. It has no secret, and its id is public.
client=${DRAIN_IOS_CLIENT_ID:-378978789782-kds89u1vu6g4h5tg6ah8bihu8hvu69i7.apps.googleusercontent.com}
printf 'namespace drain.builtin\n\npub const CLIENT_ID: str = "%s"\npub const CLIENT_SECRET: str = ""\n' \
    "$client" >"$pkg/builtin_client.blood"
(cd "$pkg" && "$blood" pkg lock >/dev/null)
# The sign-in's redirect scheme, the client id reversed (`browser.scheme`).
url_scheme=com.googleusercontent.apps.${client%.apps.googleusercontent.com}

build_lib() { # target, Xcode platform name
    mkdir -p "$xcode/lib/$2"
    (cd "$pkg" && "$blood" build drain.mobile --release --emit staticlib --target "$1" -o "$xcode/lib/$2/libdrain.a")
}
[ -n "$testflight" ] || build_lib ios-sim-arm64 iphonesimulator
[ -z "$device$testflight" ] || build_lib ios-arm64 iphoneos

# ui.ios's host, from the locked `ui` package.
hash=$(sed -n '/name: "ui"$/,/}/s/.*hash: "blake3:\(.*\)"/\1/p' "$pkg/package.lock")
ui=$XDG_CACHE_HOME/blood/v1/pkgs/$hash
cp "$ui"/ui_*.h "$xcode/Host/"
cp "$ui"/mac/*.h "$ui"/mac/*.inc "$ui/mac/metal_mac.m" "$xcode/Host/mac/"
cp "$ui/ios/BloodViewController.h" "$ui/ios/BloodViewController.m" "$here/blood/BloodApp.h" "$xcode/Host/ios/"
chmod -R u+w "$xcode/Host"
python3 -I "$here/patch_host.py" "$xcode/Host/ios/BloodViewController.m"
cp -R "$here/App" "$here/UITests" "$here/drain.xcodeproj" "$here/Info.plist" "$xcode/"
# The icon is the desktop's art, as already exported for iOS.
cp -R "$repo/assets/crimson-mail/ios/AppIcon.appiconset" "$xcode/App/Assets.xcassets/"
# The reader shares the desktop's rules for which images are fetched.
cp "$repo/tools/drain-images.h" "$xcode/App/"

if [ -n "$testflight" ]; then
    archive=$root/build/drain.xcarchive
    number=$(date -u +%Y%m%d%H%M)
    rm -rf "$archive" "$root/build/export"
    # The archive is left unsigned, so that nothing needs the Mac's keychain, locked over SSH. The
    # export signs it with Apple's cloud-managed certificate.
    xcodebuild -quiet -project "$xcode/drain.xcodeproj" -scheme drain -configuration Release \
        -destination 'generic/platform=iOS' -archivePath "$archive" -derivedDataPath "$root/build/archive" \
        CURRENT_PROJECT_VERSION="$number" DEVELOPMENT_TEAM="$team" CODE_SIGNING_ALLOWED=NO \
        DRAIN_URL_SCHEME="$url_scheme" archive
    cat >"$root/build/export.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
    <key>method</key><string>app-store-connect</string>
    <key>destination</key><string>upload</string>
    <key>signingStyle</key><string>automatic</string>
    <key>teamID</key><string>$team</string>
    <key>manageAppVersionAndBuildNumber</key><false/>
</dict></plist>
PLIST
    xcodebuild -exportArchive -archivePath "$archive" -exportPath "$root/build/export" \
        -exportOptionsPlist "$root/build/export.plist" -allowProvisioningUpdates \
        -authenticationKeyPath "$key" -authenticationKeyID "$key_id" -authenticationKeyIssuerID "$issuer"
    echo "uploaded build $number"
    exit
fi

xcodebuild -quiet -project "$xcode/drain.xcodeproj" -target drain -sdk iphonesimulator -configuration Debug \
    SYMROOT="$root/build/products" OBJROOT="$root/build/obj" CODE_SIGN_IDENTITY=- DRAIN_URL_SCHEME="$url_scheme" build
app=$root/build/products/Debug-iphonesimulator/drain.app
echo "$app"
[ -z "$device" ] || echo "For the iPhone, open $xcode/drain.xcodeproj in Xcode."

sim=${DRAIN_IOS_SIM:-}
if [ -n "$run" ]; then
    if [ -z "$sim" ]; then
        if ! xcrun simctl list devices booted | grep -q iPhone; then
            xcrun simctl list devices | grep -q 'drain iPhone' ||
                xcrun simctl create 'drain iPhone' 'iPhone 17 Pro' >/dev/null
            xcrun simctl boot 'drain iPhone'
        fi
        sim=$(xcrun simctl list devices booted | sed -n 's/.*iPhone.*(\([0-9A-F-]\{36\}\)) (Booted).*/\1/p' | head -1)
    else
        xcrun simctl boot "$sim" >/dev/null 2>&1 || true
    fi
    xcrun simctl bootstatus "$sim" >/dev/null
    xcrun simctl terminate "$sim" com.pablopunk.drain >/dev/null 2>&1 || true
    xcrun simctl install "$sim" "$app"
    # Signed out, the simulator shows the made-up inbox, for development.
    xcrun simctl launch "$sim" com.pablopunk.drain --fake
fi

if [ -n "$test" ]; then
    mkdir -p "$root/shots"
    TEST_RUNNER_SHOTS=$root/shots TEST_RUNNER_FEED=${DRAIN_IOS_FEED:-} xcodebuild -quiet -project "$xcode/drain.xcodeproj" -scheme drain \
        -destination "id=$sim" \
        -derivedDataPath "$root/build/test" CODE_SIGN_IDENTITY=- DRAIN_URL_SCHEME="$url_scheme" test
fi
