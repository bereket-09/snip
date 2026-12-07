# Snip: a free screenshot and markup tool for Mac

[![Latest release](https://img.shields.io/github/v/release/bereket-09/snip?label=download&sort=semver)](https://github.com/bereket-09/snip/releases/latest)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-lightgrey)

**Snip is a free, open-source menu bar app for macOS that captures screenshots and lets you annotate them.** Press a hotkey, drag a region, then mark it up with arrows, boxes, highlights, text, numbered steps or blur, and copy or save the result. It is a lightweight, no-account alternative for the quick "capture and annotate" part of tools like Snagit, CleanShot X or Skitch.

![Snip editor marking up a screenshot](docs/screenshots/editor.png)

> The screenshot being marked up is sample data from [RohaXterm](https://github.com/bereket-09/RohaXterm) (formerly TermDeck), not a real system.

## Download

**[Download the latest Snip.dmg](https://github.com/bereket-09/snip/releases/latest)** (macOS 14 Sonoma or later, Apple silicon and Intel).

1. Open the `.dmg` and drag **Snip** into **Applications**.
2. Snip is not notarized by Apple, so the first launch is blocked. **Right-click Snip.app → Open → Open**, or run:
   ```bash
   xattr -dr com.apple.quarantine /Applications/Snip.app
   ```
3. Snip lives in the menu bar (scissors icon). The first capture asks for **Screen Recording** permission: turn Snip on in System Settings → Privacy & Security → Screen Recording, then quit and reopen Snip.

Each release also has a `.sha256` file to check the download. You can also [build it from source](#build-from-source).

---

## Features

- **Capture from anywhere**: press **⌥⇧⌘4** or use the scissors icon in the menu bar → Capture Region, then drag a region. Space switches to picking a window, and Esc cancels.
- **Mark up what you already have**:
  - **Annotate Clipboard Image** marks up whatever ⌃⇧⌘4 just copied.
  - **Open Image…** marks up an existing file.
  - You can also use `open -a Snip shot.png`, or drop an image on the Dock icon.
- **Nine tools**: arrow, box, ellipse, line, highlight, text, numbered steps ①②③, blur/redact and crop.
- **Every mark stays editable**: select, move, resize, recolour or change its thickness. Drag text labels, or double-click to edit them.
- **Colours and thickness**: 9 colours (keys 1–9) and Small / Medium / Large strokes. Each tool remembers its own colour, so a highlight after a red arrow is yellow.
- **Undo and redo** for every change, including finished text edits.
- **Copy or save**: ⏎ copies to the clipboard and closes. ⌘S saves a PNG or JPEG. Snip asks before closing a window with marks you haven't copied or saved.
- **Scriptable**: `open snip://capture` or `open snip://clipboard` triggers Snip from Raycast, Shortcuts, Alfred or a script.
- **Open at Login** from the menu bar menu.

## Screenshots of the annotation editor

| Marked-up result (copied or saved) | Every mark type (`--selftest` output) |
|---|---|
| ![Exported result](docs/screenshots/result.png) | ![All mark types](docs/screenshots/marks.png) |

## Keyboard shortcuts for the screenshot editor

In the editor:

| Key | Tool | | Key | Action |
|---|---|---|---|---|
| V | Select / move / resize | | 1–9 | Colour |
| A | Arrow | | ⇧ while drawing | Square, circle, 45° |
| R | Box | | ← → ↑ ↓ | Nudge (⇧ = 10 pt) |
| O | Ellipse | | ⌫ | Delete selected |
| L | Line | | ⌘Z / ⇧⌘Z | Undo / redo |
| H | Highlight | | ⌘C | Copy |
| T | Text (double-click to edit) | | ⌘S | Save PNG / JPEG |
| N | Step number ①②③ | | ⏎ | Copy & close (or apply crop) |
| B | Blur / redact | | Esc | Cancel crop, deselect, close |
| C | Crop | | | |

## Tech stack

- **Swift 6 / SwiftUI + AppKit**, as a single SwiftPM executable target (`Sources/Snip`, about 1,700 lines). It has no third-party dependencies.
- **Capture** uses macOS's own region picker (`/usr/sbin/screencapture -i`).
- **Global hotkey** through Carbon `RegisterEventHotKey`.
- **Blur/redact** with Core Image (`CIFilter.pixellate`).
- **Open at Login** with `SMAppService`.

## Requirements

- macOS 14 (Sonoma) or later.
- The Xcode Command Line Tools with a Swift 6 toolchain. Full Xcode is not needed.
- **Screen Recording** permission, which the first capture asks for.

## Build from source

```bash
scripts/build-app.sh            # builds dist/Snip.app
scripts/build-app.sh --install  # also copies it to /Applications and starts it
```

The first capture asks for **Screen Recording** permission. Turn Snip on, then quit and reopen it. Without the permission, `screencapture` only sees the wallpaper; Snip tells you so instead of failing silently.

For the permission to survive rebuilds, sign with a stable identity. The build script finds a self-signed **"Snip Local"** (or "TermDeck Local") code-signing certificate by itself, or you can set `SNIP_SIGN_IDENTITY`. Without one, the app is signed ad hoc and macOS asks again after every build.

Quick check without building the app:

```bash
swift run Snip --selftest out.png   # renders a sample with every mark type, then exits
```

## Project layout

```
Package.swift             SwiftPM manifest (one executable target)
Sources/Snip/main.swift   menu bar item, URL scheme, Open at Login, --selftest entry
Sources/Snip/Editor.swift capture, hotkey, editor window, tools, marks model, rendering, self-test
scripts/build-app.sh      builds, signs and (with --install) installs dist/Snip.app
scripts/make-icon.swift   generates the app icon
Resources/AppIcon.icns    app icon
docs/screenshots/         README images
```

## Status

Snip is in daily personal use, at version 0.1.0. The only automated check is `--selftest`, which drives the editor model through every mark type, a text move and edit, and undo/redo, then renders a PNG. Signed, ready-to-run builds are on the [Releases page](https://github.com/bereket-09/snip/releases); they are ad-hoc signed and not notarized, so see [Download](#download) for the first-open step.

## License

MIT, see [LICENSE](LICENSE).
