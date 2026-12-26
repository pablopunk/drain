<p align="center"><img src="assets/icon.svg" width="128" height="128" alt="drain icon" /></p>

# drain

> Keyboard-first email

![drain](docs/favicons.png)

Prototype: the inbox is 30 fake emails, no real accounts yet. Written in [Blood](https://github.com/anomalyco/blood). Follows your Omarchy theme live.

## Keys

`j` `k` move · `x` select · `J` `K` extend · `s` same sender · `Ctrl+A` all · `e` archive · `r` read · `u` undo · `Enter` open · `c` category · `?` all keys

## AI categories (optional, off by default)

Name your own categories (`C`), connect your own [OpenRouter](https://openrouter.ai) account (`c`), and drain tags each mail; `c` then selects a whole category so `e` archives it. It never archives by itself. While on, each mail's sender, subject and first 200 characters, plus your category names and descriptions, go from your computer to OpenRouter and the model's provider, with zero data retention requested. There is no drain server. Settings are in `~/.config/drain/categories.toml`.

## Install

Needs Blood 0.0.24 and `wgpu-native` (AUR).

```sh
bin/install
```

Tested on Omarchy only. macOS is untested.

[Privacy policy](https://pablopunk.github.io/drain/privacy.html)
