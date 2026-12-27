<p align="center"><img src="assets/icon.svg" width="128" height="128" alt="drain icon" /></p>

# drain

> Keyboard-first email

![drain](docs/fake-inbox.png)

## Features

- **Bulk everything**: select with `x`, archive with `e`, undo with `u`
- **Instant**: opens on your cached inbox, syncs in the background
- **Search**: `/` looks through all your Gmail history
- **Later**: `l` sets a mail aside for 24 hours
- **Your own AI categories**: optional, off by default, with your OpenRouter key
- **No server**: talks straight to Gmail
- **Omarchy native**: follows your theme live

Press `?` for every key.

## Install

Linux (x86_64, arm64) and macOS 15 or newer (Apple silicon). Not Windows yet.

```sh
curl -fsSL https://raw.githubusercontent.com/pablopunk/drain/main/install.sh | sh
```

Run `drain` and choose the sample inbox to practice selecting, archiving, and undoing without an account. Return to sign-in when ready, or press `Enter` to [sign in with Google](docs/guide.md#gmail). Google opens in your browser and may warn that the app is unverified. You can also launch the sample directly with `drain --fake`.

[Guide](docs/guide.md) · [Privacy](https://drain.pablopunk.com/privacy)
