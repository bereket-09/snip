# Snip

**A small macOS menu bar app for screenshots you need to mark up.** Capture a region, draw arrows, boxes, highlights, text, step numbers or blur, then copy or save.

![Snip editor marking up a screenshot](docs/screenshots/editor.png)

> The screenshot being marked up is sample data from [TermDeck](https://github.com/bereket-09/termdeck), not a real system.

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

## Screenshots

| Marked-up result (copied or saved) | Every mark type (`--selftest` output) |
|---|---|
| ![Exported result](docs/screenshots/result.png) | ![All mark types](docs/screenshots/marks.png) |

## Keyboard shortcuts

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

## Build and run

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

Snip is in daily personal use, at version 0.1.0. The only automated check is `--selftest`, which drives the editor model through every mark type, a text move and edit, and undo/redo, then renders a PNG. It is not distributed; build it locally.

## License

MIT, see [LICENSE](LICENSE).
