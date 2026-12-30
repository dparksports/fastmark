# Fastmark for Mac

**A fast, quiet Markdown reader built natively for macOS.**  
Open anything from a quick note to a 100 MB file in a blink, scroll smoothly at 120 Hz, and read in a clean window designed around Apple Human Interface Guidelines.

[![License: Apache-2.0](https://img.shields.io/badge/License-Apache--2.0-blue.svg)](LICENSE)
![Platform: macOS 14+](https://img.shields.io/badge/macOS-14%2B-000000)
![Built with Swift](https://img.shields.io/badge/Swift-100%25%20Native-F05138)

---

## Easy to Use

![Three-pane native macOS window with Document Navigator](docs/mac-window.svg)

- **Three clean panes:** Browse files on the left, read in the center, and scrub the whole document with the **Navigator thumb lens** on the right.
- **Zero clutter:** Hide or resize any pane anytime—your layout is remembered automatically.
- **Drag & drop:** Drop any Markdown file or folder straight onto the window or Dock icon.

---

## Fast & Light on Memory

![Why big files open in a blink](docs/mac-speed.svg)

- **Direct disk mapping:** Files open straight from disk instead of copying 100 MB into RAM first.
- **Visible-only layout:** Only the paragraphs on your screen are typeset, keeping memory flat no matter how large the file is.
- **100% Native Swift:** Pure AppKit and CoreText—no Electron, no embedded browser, and a tiny ~616 KB executable.

---

## Smooth Graphics Engine

![Comfortable reading modes](docs/mac-reading-modes.svg)

- **Crisp Retina text:** Switch between **SF Pro** (Sans) and **New York** (Serif) with `⌘⇧R`, or pinch your trackpad to zoom.
- **Day & Night:** Follows macOS Light & Dark Mode automatically, or pick a mode in the View menu.
- **Instant Find & Live Reload:** Press `⌘F` to jump through matches (with live ticks in the Navigator), `⌘⇧F` to search an entire folder, and watch open files refresh automatically on save without losing your place.

---

## Keyboard Shortcuts

| Shortcut | Action |
|---|---|
| `⌘O` | Open a Markdown file |
| `⌘⇧O` | Open a folder |
| `⌘F` | Find in the current document |
| `⌘G` / `⌘⇧G` | Next / Previous match |
| `⌘⇧F` | Search across every file in the folder |
| `⌘⇧R` | Switch between Sans and Serif font |
| `⌘+` / `⌘-` / `⌘0` | Zoom in, zoom out, or reset size |
| `⌃⌘S` | Show or hide the Files sidebar |
| `⌥⌘I` | Show or hide the Document Navigator |
| `⌃⌘F` | Enter or exit Full Screen |

---

## Get Fastmark

### Download
Grab `Fastmark-macOS-*.zip` from [Releases](https://github.com/dparksports/fastmark/releases), unzip it, and drag **Fastmark.app** into **Applications**.

### Build from Source
Requires macOS 14+ and Xcode Command Line Tools (`xcode-select --install`).

```bash
./macos/scripts/build.sh release
open macos/build/Fastmark.app --args samples/demo.md
```

Run local CI and package a release zip:

```bash
./macos/scripts/local-ci.sh
```

---

Copyright © 2026 Dan Park.
Released under the [Apache License 2.0](LICENSE).
Made with ❤️ in California.
