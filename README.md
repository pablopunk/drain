<p align="center"><img src="assets/icon.svg" width="128" height="128" alt="drain icon" /></p>

# drain

> Keyboard-first email

![drain](docs/favicons.png)

Prototype: your Gmail inbox (the newest 100), talked to directly with no server in between. Written in [Blood](https://github.com/anomalyco/blood). Follows your Omarchy theme live.

## Keys

`j` `k` move · `x` select · `J` `K` extend · `s` same sender · `Ctrl+A` all · `e` archive · `r` read · `u` undo · `Enter` open · `c` category · `?` all keys

The mouse works too: click a mail to open it, click or drag its checkbox to select, Shift-click for a range, Ctrl- or right-click to tick one, scroll or drag the scrollbar, and click the words in the footer.

`l` sets mail aside for **Later** (`l` again brings it back). It stays in your Gmail inbox under a `Later` label, which drain creates the first time, but leaves `All`, so you can reach zero; find it in the `Later` tab (`2`).

Drain opens on your last inbox right away and syncs in the background every two minutes. Press `Ctrl+R` to refresh on demand. During sync, what you did elsewhere applies quietly, and new mail waits in a row at the top until you press `n`. The cache is `~/.cache/drain/inbox.json`, readable only by you and deleted on sign-out. Each row also shows its Gmail labels, in their Gmail colors, and a `*` when starred.

Press `:`, `Ctrl+K`, or `Cmd+K` to open the command palette, and `?` for the keys that work where you are. Inside text fields, use the modified shortcuts.

Press `/` to search Gmail history with Gmail query syntax. Enter opens a result, `n` loads another page, and `Ctrl+F` switches between the inbox and the results. Search results are read-only.

Drain shows formatted HTML inside the message reader when available, with plain text as a fallback. Press `h` to toggle between Drain’s colors and the email’s original colors. The renderer blocks scripts and remote resources. Use `a` to choose an attachment, `o` to open a supported file with the system viewer, or `d` to save it to Downloads.

## AI categories (optional, off by default)

Name your own categories (`C`, a list you edit in place: `a` adds, `i` edits, `dd` deletes), connect your own [OpenRouter](https://openrouter.ai) account (`c`), and drain tags each mail with every category it fits (it is asked a yes/no question per category, so adding or editing one leaves the others' mails where they are); each category gets a tab above the list (`Tab`, `Shift+Tab`, or `3`–`9` after `All` and `Later`; selection and actions stay within it), and `c` selects a whole category so `e` archives it. It never archives by itself. While on, each mail's sender, subject, first 200 preview characters, date, age, how it was addressed to you, list headers, Gmail tab and labels (never the body), plus your category names and descriptions, go from your computer to OpenRouter and the model's provider, with zero data retention requested. There is no drain server. Settings are in `~/.config/drain/categories.toml`.

## Gmail

Put a Google desktop OAuth client at `~/.config/drain/google-client.json`, then press `Enter` to sign in; `Ctrl+Shift+O` signs out. While the Google app is in Testing, you sign in again every 7 days. `drain --fake` shows 30 made-up emails instead.

## Motion

Short, and never in the way of the keyboard: see [docs/animation.md](docs/animation.md). drain follows the system's reduce-motion setting; `DRAIN_REDUCE_MOTION=1` or `=0` overrides it.

![archive and undo](docs/anim-triage.gif)

## Install

Needs Blood 0.0.24, `wgpu-native` (AUR), `curl`, `secret-tool` (libsecret), a C compiler, `pkg-config`, and the WebKitGTK 6.0 development files (GTK 4).

```sh
bin/install
```

Tested on Omarchy only. macOS is untested.

[Privacy policy](https://drain.pablopunk.com/privacy)
