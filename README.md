# Snip

A small macOS menu bar app for screenshots you need to mark up: capture a region,
draw arrows, boxes, highlights, text, step numbers or blur, then copy or save.

## Use

- **⌥⇧⌘4** anywhere, or the scissors icon in the menu bar → Capture Region.
  Drag a region (Space switches to picking a window, Esc cancels).
- **Annotate Clipboard Image** marks up whatever ⌃⇧⌘4 just copied.
- **Open Image…** marks up an existing file.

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

## Build

```bash
scripts/build-app.sh --install
```

Builds `dist/Snip.app`, copies it to `/Applications` and starts it. The first capture
asks for **Screen Recording** permission; turn Snip on, then quit and reopen it.
For the permission to survive rebuilds, sign with a stable identity (a self-signed
"Snip Local" code-signing certificate, or set `SNIP_SIGN_IDENTITY`).

`open snip://capture` (or `snip://clipboard`) triggers Snip from Raycast, Shortcuts or a script.

`swift run Snip --selftest out.png` renders a sample with every mark type.
