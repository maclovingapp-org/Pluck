<p align="center">
  <a href="https://macloving.app/apps/pluck"><img src="docs/icon.png" width="128" height="128" alt="Pluck app icon"></a>
</p>

<h1 align="center">Pluck for Mac</h1>

<p align="center"><strong>Your next move, beside the words.</strong></p>

<p align="center">
  <img alt="macOS: 26+" src="https://img.shields.io/badge/macOS-26%2B-1f6feb">
  <img alt="Mac: Apple silicon" src="https://img.shields.io/badge/Mac-Apple%20silicon-444">
  <img alt="License: GPL-3.0" src="https://img.shields.io/badge/License-GPL--3.0-2ea043">
  <img alt="Price: Free" src="https://img.shields.io/badge/Price-Free-8957e5">
</p>

<p align="center">
  <a href="https://macloving.app/download/pluck"><strong>Download</strong></a> ·
  <a href="https://macloving.app/apps/pluck">Website</a> ·
  <a href="#features">Features</a> ·
  <a href="#questions">Questions</a> ·
  <a href="https://macloving.app/support">Support</a>
</p>

Act on selected text in any app, from search and copy to proofreading and rewrites, without switching windows.

<!-- screenshot: docs/screenshot-light.png and docs/screenshot-dark.png go here once they exist -->

## What it does

Pluck lives in your menu bar and shows a small Quick Strip of actions beside text you select. It only offers what fits, so a link gets Open Link and a block of JSON gets Format JSON.

It's for people who write, edit or handle text all day and are tired of hopping between apps for small jobs.

Use it to:

- Fix a sentence right where you wrote it
- Look something up without losing your place
- Catch grammar slips with no internet connection

## Features

- **Context actions:** Open links, start an email, reveal a file path or do the sum when the selection calls for it.
- **Text clean-up:** Change case, trim whitespace, sort lines, wrap text and add Markdown in editable fields.
- **Writing actions:** Proofread or rewrite in a friendlier, more professional or shorter style, with every change marked first.
- **Grammar check:** Harper finds English grammar mistakes and offers to fix them all at once.
- **Spelling fixes:** Select a misspelled word and up to three corrections appear at the front of the strip.
- **Next-word prediction:** If you turn it on, suggested words appear in grey as you type, and Tab accepts them.
- **Action Deck:** Arrange actions, group them into stacks, and give individual apps their own set.
- **Your own actions:** Add web searches, URL templates, text wrappers or Apple Shortcuts, with no scripting.

## Install

1. [Download Pluck](https://macloving.app/download/pluck) from macloving.app.
2. Open the disk image and drag Pluck to Applications.
3. Open it. Pluck checks macloving.app for updates and installs them when you agree.

The download is signed and notarized by Apple. It's free, with no Macloving account.

## Requirements

- macOS 26 or later
- A Mac with Apple silicon
- Writing actions and smarter spelling need Apple Intelligence turned on. The optional Qwen model takes about 280 MB once installed.

### Permissions

| Permission | Why |
| --- | --- |
| Accessibility | Lets Pluck read the text you select and where it sits on screen, write results back, and send Copy or Paste when an app needs it. It's the only permission Pluck asks for. |

## Privacy

- **Network:** Pluck checks macloving.app for updates. If you choose the optional Qwen model and click Download, it fetches about 1 GB from Hugging Face. Your text goes out only through actions you pick, such as Search, Maps, Share, Mail or a Shortcut.
- **Your data:** Selected text is held in memory only while the strip is open and is kept out of logs and diagnostics. Personal words and phrases learned by style memory stay on this Mac, where you can review and clear them. No accounts or analytics.
- **AI:** Writing actions and prediction use Apple Intelligence's on-device model, and Qwen also runs on your Mac. No API key or online service, and Pluck sends your text to no AI server.

Read the full [privacy policy](https://macloving.app/privacy).

## Questions

### Does it work in every app?

It depends on what each app shares through Accessibility. Where it can't see a selection, ⌃⌘P briefly sends Copy to read it, then restores your clipboard.

### Will it pop up over passwords?

No. It stays silent in password fields and password managers and while your Mac is locked. You can also exclude any app or website yourself.

### What does style memory learn from?

By default, only what you accept through Pluck. You can switch it off, or let it learn from everything you type. Entries expire after 90 days unless you change that.

## Build from source

You need Xcode 27 or later. You also need Rust, which builds the Harper grammar checker.

```bash
git clone https://github.com/maclovingapp-org/Pluck.git
cd Pluck
open Pluck.xcodeproj
```

Pick the **Pluck** scheme, choose your own team under Signing & Capabilities, and press Run.

[docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) explains how the code is laid out and tested.

## Help and contributing

- Found a bug or have an idea? [Open an issue](https://github.com/maclovingapp-org/Pluck/issues).
- Want to send a change? Read [CONTRIBUTING.md](CONTRIBUTING.md) first.
- Found a security problem? Please report it privately. [SECURITY.md](SECURITY.md) explains how.

## More free Mac apps from Macloving

- [Capture Duo](https://macloving.app/apps/captureduo): Record your screen and yourself, then edit or share it.
- [ChatBase](https://macloving.app/apps/chatbase): Messenger and Instagram messages in one Mac window.
- [ClipboardPop](https://github.com/maclovingapp-org/ClipboardPop): A fast, private clipboard history in your menu bar.
- [Laterly](https://github.com/maclovingapp-org/Laterly): Save links to read later, and keep a clean copy of every article on your Mac.

See [all apps](https://macloving.app/apps).

## License

Pluck is released under the [GPL-3.0 license](LICENSE). Third-party parts keep their own licenses.

The Macloving and Pluck names, logos and icons are not covered by that license. Please use your own if you publish a changed version.

© 2026 Macloving, a Space Cherries LLC product.
