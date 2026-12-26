<p align="center"><img src="assets/icon.svg" width="128" height="128" alt="drain icon" /></p>

# drain

> Keyboard-first email

![drain](docs/favicons.png)

Prototype: your Gmail inbox (the newest 100), talked to directly with no server in between. Written in [Blood](https://github.com/anomalyco/blood). Follows your Omarchy theme live.

## Keys

`j` `k` move · `x` select · `J` `K` extend · `s` same sender · `Ctrl+A` all · `e` archive · `r` read · `u` undo · `Enter` open · `?` all keys

## Gmail

Put a Google desktop OAuth client at `~/.config/drain/google-client.json`, then press `Enter` to sign in; `Ctrl+Shift+O` signs out. While the Google app is in Testing, you sign in again every 7 days. `drain --fake` shows 30 made-up emails instead.

## Install

Needs Blood 0.0.24, `wgpu-native` (AUR), `curl` and `secret-tool` (libsecret).

```sh
bin/install
```

Tested on Omarchy only. macOS is untested.

[Privacy policy](https://pablopunk.github.io/drain/privacy.html)
