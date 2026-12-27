#!/bin/sh
# Install, update or remove drain from its GitHub releases. No sudo, nothing outside your home.
#
#   curl -fsSL https://raw.githubusercontent.com/pablopunk/drain/main/install.sh | sh
#   curl -fsSL https://raw.githubusercontent.com/pablopunk/drain/main/install.sh | sh -s -- --uninstall
#
# Linux goes to ~/.local (or PREFIX). macOS gets ~/Applications/drain.app (or DRAIN_APP_DIR) and
# a `drain` command in ~/.local/bin. A copy of this script ships inside every release and is how
# an installed drain updates itself.
#
#   --version vX.Y.Z  install that release
#   --uninstall       remove drain; settings and cache stay
#   --update          install a newer release, if there is one (run by drain itself)
#   --status FILE     with --update, keep FILE saying how it goes, for drain to show
#   --from DIR        install a package built by bin/package
set -eu

releases=${DRAIN_RELEASES_URL:-https://github.com/pablopunk/drain/releases}
prefix=${PREFIX:-${HOME:?HOME is not set}/.local}
apps=${DRAIN_APP_DIR:-$HOME/Applications}
bundle_id=com.pablopunk.drain
mode=install
tmp=""
stage=""
lockdir=""
log=""
status_file=""
reason=other

say() { printf '%s\n' "$*"; }
warn() { printf 'drain: %s\n' "$*" >&2; }
die() { warn "$*"; exit 1; }

# One line for drain to read, never half written.
report() {
  [ -n "$status_file" ] || return 0
  mkdir -p "$(dirname "$status_file")"
  printf '%s\n' "$*" >"$status_file.$$" && mv -f "$status_file.$$" "$status_file"
}

cleanup() {
  status=$?
  [ "$status" = 0 ] || report "failed $reason"
  [ -z "$tmp" ] || rm -rf "$tmp"
  [ -z "$stage" ] || rm -rf "$stage"
  [ -z "$lockdir" ] || rm -rf "$lockdir"
  # A background update leaves its output behind only when it failed.
  if [ -n "$log" ] && [ -f "$log.$$" ]; then
    if [ "$status" = 0 ]; then rm -f "$log.$$" "$log"; else
      { echo "Update failed:"; cat "$log.$$"; } >"$log"
      rm -f "$log.$$"
    fi
  fi
}

is_version() {
  case $1 in *[!v0-9.]* | "") return 1 ;; esac
  printf '%s\n' "$1" | grep -Eq '^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$'
}

# Whether version $1 is newer than $2.
is_newer() {
  awk -v a="${1#v}" -v b="${2#v}" 'BEGIN {
    split(a, x, "."); split(b, y, ".")
    for (i = 1; i <= 3; i++) if (x[i] + 0 != y[i] + 0) exit !(x[i] + 0 > y[i] + 0)
    exit 1
  }'
}

# Sets `os` and `target`, or says why there is no build for this machine.
detect_platform() {
  system=$(uname -s)
  arch=$(uname -m)
  case $system in
    Linux)
      os=linux
      case $arch in
        x86_64 | amd64) target=linux-x86_64 ;;
        aarch64 | arm64) target=linux-arm64 ;;
        *) die "there is no drain build for Linux on $arch, only x86_64 and arm64." ;;
      esac
      ;;
    Darwin)
      os=macos
      # `uname -m` says x86_64 under Rosetta, so ask the hardware.
      [ "$(sysctl -n hw.optional.arm64 2>/dev/null || true)" = 1 ] ||
        die "there is no drain build for Intel Macs, only Apple silicon."
      release=$(sw_vers -productVersion)
      [ "${release%%.*}" -ge 15 ] || die "drain needs macOS 15 or newer; this is $release."
      target=macos-arm64
      ;;
    MINGW* | MSYS* | CYGWIN* | Windows*) die "drain doesn't run on Windows yet." ;;
    *) die "there is no drain build for $system, only Linux and macOS." ;;
  esac
}

# Prebuilt Linux programs are linked against glibc 2.36.
check_glibc() {
  libc=$(getconf GNU_LIBC_VERSION 2>/dev/null) ||
    die "drain needs glibc 2.36 or newer; this system uses another C library."
  version=${libc##* }
  major=${version%%.*}
  minor=${version#*.}
  minor=${minor%%.*}
  if [ "$major" -lt 2 ] || { [ "$major" -eq 2 ] && [ "$minor" -lt 36 ]; }; then
    die "drain needs glibc 2.36 or newer (Debian 12, Ubuntu 24.04, Fedora 37); this system has $version."
  fi
}

# curl, held to https, or to plain http for a server on this machine (the tests).
fetch() {
  case $releases in
    https://*) protocol='=https' ;;
    http://127.0.0.1:* | http://localhost:*) protocol='=http' ;;
    *) die "refusing to download from $releases" ;;
  esac
  curl -fsSL --proto "$protocol" --proto-redir "$protocol" --connect-timeout 20 --max-time 900 "$@"
}

latest_version() {
  url=$(fetch -I -o /dev/null -w '%{url_effective}' "$releases/latest") ||
    die "couldn't reach $releases"
  tag=${url##*/}
  is_version "$tag" || die "there is no published drain release at $releases"
  printf '%s\n' "$tag"
}

sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1"
  elif command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1"
  else die "need sha256sum or shasum to check the download"
  fi | cut -d' ' -f1
}

# Downloads release $1 for this machine, checks it, and unpacks it into $tmp/files.
download() {
  asset=drain-$target.tar.gz
  reason=download
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/drain-install.XXXXXXXX")
  fetch -o "$tmp/SHA256SUMS" "$releases/download/$1/SHA256SUMS" ||
    die "release $1 has no SHA256SUMS; it can't be installed this way."
  want=$(awk -v name="$asset" '$2 == name { print $1 }' "$tmp/SHA256SUMS")
  [ "${#want}" = 64 ] || die "release $1 has no $asset"
  say "Downloading drain $1 for $target..."
  fetch -o "$tmp/$asset" "$releases/download/$1/$asset" || die "couldn't download $asset"
  reason=checksum
  [ "$(sha256_of "$tmp/$asset")" = "$want" ] || die "$asset doesn't match its SHA-256; nothing was changed."
  reason=release
  tar -tzf "$tmp/$asset" >"$tmp/names" || die "$asset is not a readable archive"
  if grep -Eq '^/|(^|/)\.\.(/|$)' "$tmp/names"; then die "$asset has unsafe paths; nothing was changed."; fi
  if tar -tvzf "$tmp/$asset" | grep -Evq '^[-d]'; then die "$asset has links or special files; nothing was changed."; fi
  mkdir "$tmp/files"
  tar -xzf "$tmp/$asset" -C "$tmp/files"
}

# The libraries the program at $1 asks for that this system lacks.
missing_libraries() {
  { ldd "$1" 2>/dev/null || true; } | awk '/not found/ { print $1 }' | sort -u | tr '\n' ' '
}

packages_hint() {
  say "  Debian/Ubuntu: sudo apt install libwayland-client0 libxkbcommon0 libxcb1 libxcb-randr0 libharfbuzz0b libfontconfig1 libfreetype6 libvulkan1 mesa-vulkan-drivers libwebkitgtk-6.0-4 libsecret-tools curl"
  say "  Fedora:        sudo dnf install libwayland-client libxkbcommon libxcb harfbuzz fontconfig freetype vulkan-loader mesa-vulkan-drivers webkitgtk6.0 libsecret curl"
  say "  Arch:          sudo pacman -S wayland libxkbcommon libxcb harfbuzz fontconfig freetype2 vulkan-icd-loader webkitgtk-6.0 libsecret curl"
}

check_linux() {
  missing=$(missing_libraries "$1/drain")
  if [ -n "$missing" ]; then
    warn "these libraries are missing, so drain can't start: $missing"
    packages_hint >&2
    die "install them and run this again; nothing was changed."
  fi
  "$1/drain" --version >/dev/null || die "the new drain doesn't start on this system; nothing was changed."
  missing=$(missing_libraries "$1/drain-html-reader")
  if [ -n "$missing" ]; then
    warn "HTML mail will show as plain text until these are installed (WebKitGTK 6.0): $missing"
  fi
  ldconfig=$(command -v ldconfig || echo /sbin/ldconfig)
  if [ -x "$ldconfig" ] && ! "$ldconfig" -p | grep -q 'libvulkan\.so\.1'; then
    warn "no Vulkan loader found (libvulkan.so.1); drain needs it and a Vulkan driver to open its window."
  fi
  if ! command -v secret-tool >/dev/null 2>&1; then
    warn "without secret-tool (libsecret) your sign-in is kept in a file only you can read, not the keyring."
  fi
}

# One installer at a time. A lock left by a dead process is taken over.
lock() {
  mkdir -p "$prefix/lib/drain"
  dir=$prefix/lib/drain/install.lock
  while ! mkdir "$dir" 2>/dev/null; do
    pid=$(cat "$dir/pid" 2>/dev/null || true)
    if [ -n "$pid" ] && ! kill -0 "$pid" 2>/dev/null; then
      rm -rf "$dir"
    elif [ "$mode" = update ]; then
      # The other one keeps the log: leave it as it is.
      report busy
      rm -f "$log.$$"
      exit 0
    else
      die "another drain install is running (if not, remove $dir)"
    fi
  done
  lockdir=$dir
  echo $$ >"$dir/pid"
}

# A `drain` command that runs the program at $1.
write_launcher() {
  mkdir -p "$prefix/bin"
  quoted=$(printf '%s' "$1" | sed "s/'/'\\\\''/g")
  printf '#!/bin/sh\nexec '\''%s'\'' "$@"\n' "$quoted" >"$prefix/bin/.drain.$$"
  chmod 755 "$prefix/bin/.drain.$$"
  mv -f "$prefix/bin/.drain.$$" "$prefix/bin/drain"
}

# Ubuntu keeps programs from creating the user namespaces WebKit's sandbox needs. Ask the
# reader itself, where there is a screen to ask it on.
check_sandbox() {
  [ "$(cat /proc/sys/kernel/apparmor_restrict_unprivileged_userns 2>/dev/null || true)" = 1 ] || return 0
  [ -n "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ] || return 0
  [ -z "$(missing_libraries "$1")" ] || return 0
  if ! echo '<p>drain</p>' | "$1" original dark 'rgb(0,0,0)' 'rgb(0,0,0)' 'rgb(0,0,0)' 'rgb(0,0,0)' >/dev/null 2>&1; then
    warn "HTML mail will show as plain text: this system keeps WebKit's sandbox from starting."
    warn "To allow it for drain, see https://github.com/pablopunk/drain/blob/main/docs/guide.md#ubuntu"
  fi
}

# $1 as the replacement half of a `sed s#..#..#`.
sed_safe() { printf '%s' "$1" | sed 's/[&#\\]/\\&/g'; }

# Installs the package directory $1 (holding `drain/`) as release $2.
install_linux() {
  root=$prefix/lib/drain
  mkdir -p "$root/releases"
  stage=$(mktemp -d "$root/releases/.stage.XXXXXXXX")
  cp -R "$1/drain/." "$stage/"
  chmod 755 "$stage"
  check_linux "$stage"
  name=$2-${stage##*.}
  mv "$stage" "$root/releases/$name"
  stage=""
  previous=$(readlink "$root/current" 2>/dev/null || true)
  previous=${previous##*/}
  # One rename switches the program, its reader and its libraries together.
  ln -s "releases/$name" "$root/.current.$$"
  mv -Tf "$root/.current.$$" "$root/current"
  write_launcher "$root/current/drain"
  [ "$mode" = update ] || check_sandbox "$root/releases/$name/drain-html-reader"

  icon=$prefix/share/icons/hicolor/scalable/apps/drain.svg
  mkdir -p "${icon%/*}" "$prefix/share/applications"
  cp "$root/current/drain.svg" "$icon"
  command=$prefix/bin/drain
  case $command in *" "*) command="\"$command\"" ;; esac
  sed -e "s#^Exec=drain#Exec=$(sed_safe "$command")#" -e "s#^Icon=drain#Icon=$(sed_safe "$icon")#" \
    "$root/current/drain.desktop" >"$prefix/share/applications/drain.desktop"
  for size in 16 24 32 48 64 128 256 512; do rm -f "$prefix/share/icons/hicolor/${size}x$size/apps/drain.png"; done
  rm -f "$prefix/bin/drain-html-reader"
  gtk-update-icon-cache -q -t "$prefix/share/icons/hicolor" 2>/dev/null || true
  update-desktop-database -q "$prefix/share/applications" 2>/dev/null || true

  # Keep this release and the one before it; a drain still running uses the latter.
  for old in "$root"/releases/*; do
    case ${old##*/} in "$name" | "$previous") ;; *) rm -rf "$old" ;; esac
  done
}

# Whether the app at $1 is drain's own.
is_drain_app() {
  grep -q "<string>$bundle_id</string>" "$1/Contents/Info.plist" 2>/dev/null
}

# Installs the package directory $1 (holding `drain.app`).
install_macos() {
  dest=$apps/drain.app
  if [ -e "$dest" ] && ! is_drain_app "$dest"; then die "$dest is some other app; move it away first."; fi
  mkdir -p "$apps"
  stage=$apps/.drain-new.$$.app
  rm -rf "$stage"
  cp -R "$1/drain.app" "$stage"
  "$stage/Contents/MacOS/drain" --version >/dev/null || die "the new drain doesn't start on this system; nothing was changed."
  keep=$prefix/lib/drain/previous
  rm -rf "$keep"
  mkdir -p "$keep"
  if [ -e "$dest" ]; then mv "$dest" "$keep/drain.app"; fi
  if ! mv "$stage" "$dest"; then
    [ ! -e "$keep/drain.app" ] || mv "$keep/drain.app" "$dest"
    die "couldn't put the new app in place; the old one is back."
  fi
  stage=""
  [ "$mode" = update ] || write_launcher "$dest/Contents/MacOS/drain"
}

uninstall() {
  if [ "$os" = macos ]; then
    if is_drain_app "$apps/drain.app"; then rm -rf "$apps/drain.app"; fi
    rm -f "$prefix/bin/drain"
  else
    rm -f "$prefix/bin/drain" "$prefix/bin/drain-html-reader" "$prefix/share/applications/drain.desktop" \
      "$prefix/share/icons/hicolor/scalable/apps/drain.svg"
    for size in 16 24 32 48 64 128 256 512; do rm -f "$prefix/share/icons/hicolor/${size}x$size/apps/drain.png"; done
  fi
  rm -rf "$prefix/lib/drain"
  say "drain removed. Settings in ~/.config/drain and the cache in ~/.cache/drain are still there."
}

# Run by the installed drain: stays quiet, and leaves alone anything it can't better.
update() {
  if [ "${DRAIN_NO_UPDATE:-}" = 1 ] || [ -n "${DRAIN_FAKE:-}" ] ||
    [ -e "${XDG_CONFIG_HOME:-$HOME/.config}/drain/no-update" ]; then
    report off
    return 0
  fi
  # A terminal closing must not stop an install half way.
  trap '' HUP INT
  self=$(cd "$(dirname "$0")" && pwd -P)
  case $self in
    */drain.app/Contents/Resources) apps=${self%/drain.app/Contents/Resources} ;;
    */lib/drain/releases/*) prefix=${self%/lib/drain/releases/*} ;;
    *) die "this copy of the updater isn't part of an installed drain" ;;
  esac
  current=$(cat "$self/VERSION")
  is_version "$current" || die "the installed version, $current, is not a release"

  cache=${XDG_CACHE_HOME:-$HOME/.cache}/drain
  mkdir -p "$cache"
  log=$cache/update.log
  exec >"$log.$$" 2>&1

  lock
  # Another launch may have updated while this one waited to start.
  if [ "$os" = linux ]; then current=$(cat "$prefix/lib/drain/current/VERSION"); else
    current=$(cat "$apps/drain.app/Contents/Resources/VERSION")
  fi
  reason=offline
  latest=$(latest_version)
  if ! is_newer "$latest" "$current"; then
    report "installed $current"
    return 0
  fi
  reason=system
  [ "$os" != linux ] || check_glibc
  report "downloading $latest"
  download "$latest"
  check_version "$latest"
  report "installing $latest"
  "install_$os" "$tmp/files" "$latest"
  report "installed $latest"
}

# The package in $tmp/files must be the release it was downloaded as.
check_version() {
  if [ "$os" = linux ]; then file=$tmp/files/drain/VERSION; else file=$tmp/files/drain.app/Contents/Resources/VERSION; fi
  [ "$(cat "$file" 2>/dev/null)" = "$1" ] || die "the download is not drain $1; nothing was changed."
}

main() {
  wanted=""
  from=""
  while [ $# -gt 0 ]; do
    case $1 in
      --update) mode=update ;;
      --uninstall) mode=uninstall ;;
      --version) [ $# -ge 2 ] || die "--version needs a release, like v0.0.3"; wanted=$2; shift ;;
      --status) [ $# -ge 2 ] || die "--status needs a file"; status_file=$2; shift ;;
      --from) [ $# -ge 2 ] || die "--from needs a directory"; from=$2; shift ;;
      -h | --help) say "usage: install.sh [--version vX.Y.Z] [--uninstall]"; return 0 ;;
      *) die "unknown option $1" ;;
    esac
    shift
  done
  trap cleanup EXIT
  trap 'exit 130' INT TERM
  detect_platform

  case $mode in
    uninstall) uninstall; return 0 ;;
    update) update; return 0 ;;
  esac

  if [ -n "$from" ]; then
    if [ "$os" = linux ]; then version=$(cat "$from/drain/VERSION"); else
      version=$(cat "$from/drain.app/Contents/Resources/VERSION")
    fi
    is_version "$version" || die "$from is not a drain package"
    lock
  else
    command -v curl >/dev/null 2>&1 || die "curl is needed, to download drain and to talk to Gmail."
    [ "$os" != linux ] || check_glibc
    version=${wanted:-$(latest_version)}
    is_version "$version" || die "$version is not a release version, like v0.0.3"
    lock
    download "$version"
    check_version "$version"
    from=$tmp/files
  fi
  "install_$os" "$from" "$version"

  if [ "$os" = macos ]; then
    say "drain $version is in $apps/drain.app."
  else
    say "drain $version is installed."
  fi
  case :$PATH: in
    *":$prefix/bin:"*) say "Run \`drain\`, or try it without an account: \`drain --fake\`." ;;
    *) say "$prefix/bin is not in your PATH; run $prefix/bin/drain, or try $prefix/bin/drain --fake." ;;
  esac
}

main "$@"
