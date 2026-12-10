<p align="center"><img src="icon/icon_1024.png" width="128" alt="100shot"></p>

<h1 align="center">100shot</h1>

<p align="center">A free, open-source screenshot tool for Mac: scrolling capture, social-media style text, hand-drawn annotations, device frames, and one-sentence AI beautify</p>

<p align="center"><a href="README.md">简体中文</a> | English</p>

---

> The app interface is currently in Chinese only.

## Download

Get the latest `100shot-<version>.zip` from [Releases](https://github.com/prompt2app/100shot/releases), unzip it and drag the app into Applications.

- macOS 14 or later, Apple silicon and Intel
- On first capture, allow **Screen Recording** in System Settings → Privacy & Security

## Features

- **Capture**: region, window (click to select), full screen, magnifier and color picker; scrolling (long) screenshots with auto-scroll; multi-window capture (Shift-click); last region, fixed size, delayed capture; OCR (Chinese, English, Japanese, Korean); pin to screen
- **Annotate**: rectangle, ellipse, diamond, arrow, line, pen, mosaic, numbered markers, text, eraser
- **Hand-drawn style** (Excalidraw-like): sketchy lines, arrowhead styles, shape fills, opacity
- **Text themes**: one click applies font, style, color and size (bold headline, sticker label, highlighter, calligraphy, handwriting…)
- **Whiteboard**: draw on a frozen screen (⌥B), or open a blank blackboard / whiteboard from the menu bar
- **Device frames**: Mac window, browser, MacBook, iPhone, iPad, transparent background by default
- **AI beautify**: describe what you want (typing or dictation) and a Gemini image model edits the screenshot. Bring your own API key
- Export PNG / JPG / HEIC / TIFF

## Shortcuts

| Action | Default |
|---|---|
| Capture | ⌥A |
| Capture last region | ⌥X |
| Fixed-size capture | ⌥G |
| Window under cursor | ⌥Z |
| Delayed capture | ⌥D |
| Device frame capture | ⌥R |
| Scrolling capture | ⌥L |
| Capture & OCR | ⌥O |
| Screen whiteboard | ⌥B |

All shortcuts can be changed in Settings.

## Build from source

Requires Xcode Command Line Tools:

```bash
git clone https://github.com/prompt2app/100shot.git
cd 100shot
./build.sh install
```

## License

Code is [MIT](LICENSE). Bundled fonts are under the SIL Open Font License, see [Fonts/OFL.txt](Fonts/OFL.txt).
