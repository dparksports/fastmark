# Fastmark for Mac

**A fast, quiet Markdown reader built for macOS.**  
Open anything from a quick note to a 100 MB log or documentation file in a blink, scroll smoothly at 120 Hz, and read in a clean window designed around Apple Human Interface Guidelines.

[![License: Apache-2.0](https://img.shields.io/badge/License-Apache--2.0-blue.svg)](LICENSE)
![Platform: macOS 14+](https://img.shields.io/badge/macOS-14%2B-000000)
![Built with Swift](https://img.shields.io/badge/Swift-100%25%20Native-F05138)

![Three-pane native macOS window](docs/mac-window.svg)

---

## Why Fastmark

![Why big files open in a blink](docs/mac-speed.svg)

- **Instant opening:** Fastmark maps files straight from disk instead of copying everything into memory first.
- **Flat memory:** Only the paragraphs currently visible on your screen are formatted, so even massive documents stay light and responsive.
- **100% Native Mac:** Written purely in Swift using AppKit and CoreText — no Electron, no embedded browser, and a tiny ~616 KB executable.

---

## Comfortable Reading, Day or Night

![Comfortable reading modes](docs/mac-reading-modes.svg)

- **Three-pane Mac layout:** Browse files on the left, read in a centered editorial column in the middle, and jump between headings in the Outline on the right. Hide or resize any pane anytime.
- **Light & Dark Mode:** Follows your Mac automatically, with a View menu option to lock Light or Dark.
- **Sans or Serif reading font:** Switch between crisp **SF Pro** and book-like **New York** serif with `⌘⇧R`, or pinch your trackpad to zoom.
- **Find & Folder Search:** Press `⌘F` to jump through matches in the current file, or `⌘⇧F` to search across every Markdown file in a folder.
- **Live Reload:** When another app or editor saves the file you're reading, Fastmark updates automatically and keeps your scroll position.
- **Full Markdown support:** Headings, bold/italic/strikethrough, inline code, links, blockquotes, nested & task checklists, fenced code blocks with language badges, tables, horizontal rules, and local images.

---

## Keyboard Shortcuts

| Shortcut | What it does |
|---|---|
| `⌘O` | Open a Markdown file |
| `⌘⇧O` | Open a folder |
| `⌘F` | Find in the current document |
| `⌘G` / `⌘⇧G` | Next / Previous match |
| `⌘⇧F` | Search across every file in the folder |
| `⌘⇧R` | Switch between Sans and Serif reading font |
| `⌘+` / `⌘-` / `⌘0` | Zoom in, zoom out, or reset size (or pinch on Trackpad) |
| `⌃⌘S` | Show or hide the Files sidebar |
| `⌥⌘I` | Show or hide the Outline panel |
| `⌃⌘F` | Enter or exit Full Screen |

---

## Getting Fastmark

### Option 1: Download a Release
Grab the latest `Fastmark-macOS-*.zip` from [Releases](https://github.com/dparksports/fastmark/releases), unzip it, and drag **Fastmark.app** into your **Applications** folder.

### Option 2: Build from Source
Requires macOS 14 or newer and Xcode Command Line Tools (`xcode-select --install`).

```bash
./macos/scripts/build.sh release
open macos/build/Fastmark.app --args samples/demo.md
```

To run the full local CI check and create a release zip:

```bash
./macos/scripts/local-ci.sh v2026.12.29
```

---

## License

Released under the [Apache License 2.0](LICENSE).
