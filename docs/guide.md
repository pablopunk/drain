# drain guide

## Keys

`j` `k` move · `x` select · `J` `K` extend · `s` same sender · `Ctrl+A` all · `e` archive · `r` read · `u` undo · `Enter` open · `f` links · `c` category · `?` all keys

The mouse works too: click a mail to open it, click or drag its checkbox to select, Shift-click for a range, Ctrl- or right-click to tick one, scroll or drag the scrollbar, and click the words in the footer.

`l` sets mail aside for **Later** for 24 hours (`l` again brings it back). It stays in your Gmail inbox under a `Later` label, which drain creates the first time, but leaves `All`; find it in the `Later` tab (`2`) with its remaining time. Drain stores the deadline locally with its account's address and removes the label when it is due. Drain must be running and connected to Gmail to bring it back; overdue mail returns after the next launch or successful connection. Existing Later labels without a local deadline stay there until you bring them back yourself.

Drain opens on your last inbox right away and syncs in the background every two minutes. Press `Ctrl+R` to refresh on demand. During sync, what you did elsewhere applies quietly, and new mail waits in a row at the top until you press `n`. A sync asks Gmail only what changed. The first one shows the newest mail right away and loads older mail behind it, at a pace Gmail allows, up to the newest 3,000; the count then reads like `3000+ left`. The cache is `~/.cache/drain/inbox.json`, readable only by you. It covers every account; signing out of one removes its part, and signing out of the last deletes the file. Each row also shows its Gmail labels, in their Gmail colors, and a `*` when starred.

Press `:`, `Ctrl+K`, or `Cmd+K` to open the command palette, and `?` for the keys that work where you are. Inside text fields, use the modified shortcuts.

Press `/` to search Gmail history with Gmail query syntax. Enter opens a result, `n` loads another page, and `Ctrl+F` switches between the inbox and the results. Use `x` to select results and `Ctrl+A` to select all loaded results. Archive with `e`, toggle read status with `r`, set aside with `l`, and undo with `u`. If a Gmail write fails, press `Ctrl+S` to retry the queued changes.

Drain shows formatted HTML inside the message reader when available, with plain text as a fallback. Press `h` to toggle between Drain’s colors and the email’s original colors. The renderer blocks scripts and remote resources.

Remote images are off until you press `i` on a mail, and the choice lasts for that mail until you quit; images attached to the mail show by themselves. Loading them shows each image’s host your IP address and that you opened the mail. Tracking pixels (1–2 px images and known open trackers) are never loaded.

Click a link in formatted mail to open it in your browser; the footer names where it goes while the pointer is on it. Without the mouse, press `f` and type a link’s label. While the labels are up, `Tab` and `Shift+Tab` go from link to link, naming each (`Enter` opens it), `j` and `k` scroll the mail, and `Esc` cancels. Only web and mail addresses open. Links in plain-text mail work the same way.

Drag over a mail’s text to select it (double-click takes a word, three clicks a paragraph, Shift-click extends), or press `Ctrl+A` for all of it. `Ctrl+C` copies the selection, or the whole mail when nothing is selected, and `Esc` clears it.

An open mail shows who sent it and when; press `m` or click that line for all its headers.

Use `a` to choose an attachment, `o` to open a supported file with the system viewer, or `d` to save it to Downloads.

## AI categories (optional, off by default)

Name your own categories (`C`, a list you edit in place: `a` adds, `i` edits, `dd` deletes), connect your own [OpenRouter](https://openrouter.ai) account (`c`), and drain tags each mail with every category it fits (it is asked a yes/no question per category, so adding or editing one leaves the others' mails where they are); each category gets a tab above the list (`Tab`, `Shift+Tab`, or `3`–`9` after `All` and `Later`; selection and actions stay within it), and `c` selects a whole category so `e` archives it. It never archives by itself. While on, each mail's sender, subject, first 200 preview characters, date, age, how it was addressed to you, list headers, Gmail tab and labels (never the body), plus your category names and descriptions, go from your computer to OpenRouter and the model's provider, with zero data retention requested. There is no drain server. Settings are in `~/.config/drain/categories.toml`.

## Gmail

Press `Enter` to sign in with Google in your browser; `Ctrl+Shift+O` signs out.

**Several accounts:** choose **Add another account** in the command palette (`:`) and pick it on Google's page; the inbox stays usable meanwhile. All accounts share one list, one search and one undo, and each row names its account. **Sign out of …** in the palette removes one account. If one account's sign-in expires, the others keep working and the palette offers **Sign in again**.

Google hasn't verified drain yet, so it warns that "Google hasn't verified this app": choose **Advanced**, then **Go to drain**. Google also limits an unverified app to 100 users.

To use your own Google Cloud project instead, save its desktop OAuth client as `~/.config/drain/google-client.json`; drain then uses that one. A drain you build from source carries no client, so it needs this file.

## Motion

Short, and never in the way of the keyboard: see [docs/animation.md](animation.md). drain follows the system's reduce-motion setting; `DRAIN_REDUCE_MOTION=1` or `=0` overrides it.

![archive and undo](anim-triage.gif)

## Install

```sh
curl -fsSL https://raw.githubusercontent.com/pablopunk/drain/main/install.sh | sh
```

It downloads the latest release for your machine, checks its SHA-256 and installs it for you alone, without `sudo`. To remove drain, run it again as `... | sh -s -- --uninstall`; your settings and cache stay. Set `PREFIX` to use another place than `~/.local`.

**Linux** (x86_64, arm64): glibc 2.36 or newer (Debian 12, Ubuntu 24.04, Fedora, Arch), Wayland or X11, a Vulkan driver, `curl`, and the usual desktop libraries (Wayland, XCB, xkbcommon, FreeType, HarfBuzz, Fontconfig); the installer names any that are missing. Optional: WebKitGTK 6.0 to show formatted mail, `secret-tool` (libsecret) to keep the sign-in in your keyring rather than a file only you can read, and `xdg-open`. wgpu-native comes in the download; on arm64 it is built to also run on Asahi.

**macOS** (15 or newer, Apple silicon): `~/Applications/drain.app` and a `drain` command in `~/.local/bin`. Nothing else is needed. Where this guide says `Ctrl`, use `Cmd`. The app is not signed with an Apple Developer certificate or notarized. The command above doesn't mark it as quarantined, so it opens normally; if you download an archive with a browser instead, macOS refuses to open it until you allow it in **System Settings > Privacy & Security > Open Anyway**.

**Windows** and Intel Macs are not supported.

### Ubuntu

Ubuntu 24.04 and newer keep programs from creating the user namespaces that WebKit's sandbox needs, so formatted mail shows as plain text. To allow it for drain's HTML reader alone:

```sh
sudo tee /etc/apparmor.d/drain-html-reader >/dev/null <<'END'
abi <abi/4.0>,
include <tunables/global>
profile drain-html-reader @{HOME}/.local/lib/drain/releases/*/drain-html-reader flags=(unconfined) {
  userns,
}
END
sudo apparmor_parser -r /etc/apparmor.d/drain-html-reader
```

### Updates

On a normal launch, and every 6 hours while it stays open, drain checks the latest release in the background. A newer one is downloaded, checked against its SHA-256 and swapped in, keeping the one before. The footer then says it is ready: it starts on your next launch, or right away with **Restart drain** in the command palette (`:`), once your pending changes are saved. **Check for updates** there checks now and says how it went. A failed update leaves the installed version alone and says why in `~/.cache/drain/update.log`. A build run from the checkout has no updater. GitHub receives the request, but no mail data. The checksum comes from the same release, so it protects the download, not against a tampered release. Set `DRAIN_NO_UPDATE=1` or create `~/.config/drain/no-update` to turn updates off.

## Building from source

Needs [Blood](https://github.com/anomalyco/blood) 0.0.24 and:

- Linux: Clang 19 or newer, a C compiler, `pkg-config`, [wgpu-native](https://github.com/gfx-rs/wgpu-native) v29 with its headers where the compiler looks (on Arch, `wgpu-native` from the AUR), and the development files for Wayland, XCB, xkbcommon, FreeType, HarfBuzz, Fontconfig and WebKitGTK 6.0.
- macOS: the Xcode Command Line Tools 16.3 or newer.

```sh
git clone https://github.com/pablopunk/drain && cd drain
bin/install
```

This installs like a release does, so it updates to newer releases too. `packaging/build-linux.sh OUT` builds the Linux release archive in a container.

## Releasing

Set `VERSION`, `drain.buildinfo.VERSION` and `package.blood` to the new version, and push the commit and a `vX.Y.Z` tag. The [release workflow](../.github/workflows/release.yml) builds and tests every target and publishes the archives with `SHA256SUMS`, plus `drain-source.tar.gz`, which drain v0.0.2 updates from. It needs the repository secrets `DRAIN_GOOGLE_CLIENT_ID` and `DRAIN_GOOGLE_CLIENT_SECRET`. Running the workflow by hand on a branch builds everything and publishes nothing.
