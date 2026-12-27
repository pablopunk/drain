<p align="center"><img src="assets/icon.svg" width="128" height="128" alt="drain icon" /></p>

# drain

> Keyboard-first email

![drain](docs/fake-inbox.png)

## Features

- **Bulk everything**: select with `x`, archive with `e`, undo with `u`
- **Instant**: opens on your cached inbox, syncs in the background
- **Search**: `/` looks through all your Gmail history
- **Later**: `l` sets a mail aside
- **Your own AI categories**: optional, off by default, with your OpenRouter key
- **No server**: talks straight to Gmail
- **Omarchy native**: follows your theme live

Press `?` for every key.

## Install

Linux only for now, with [Blood](https://github.com/anomalyco/blood) 0.0.24 and [these dependencies](docs/guide.md#install):

```sh
git clone https://github.com/pablopunk/drain && cd drain
bin/install
```

Then [add a Google OAuth client](docs/guide.md#gmail) to sign in, or try it with `drain --fake`.

[Guide](docs/guide.md) · [Privacy](https://drain.pablopunk.com/privacy)
