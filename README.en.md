<p align="center"><img src="icon/icon_1024.png" width="128" alt="100shot"></p>

<h1 align="center">100shot</h1>

<p align="center">A completely free screenshot tool for Mac: TikTok / Xiaohongshu style text in one click, device frames, a blackboard to draw on, and one-sentence AI image editing</p>

<p align="center"><a href="https://prompt2app.dev/en/apps/100shot/">Download</a> · <a href="https://prompt2app.dev/en/apps/100shot/">Website</a></p>

<p align="center"><a href="README.md">简体中文</a> | English</p>

---

> Generated online with **[Prompt2App](https://prompt2app.dev)** — describe the app you want in one sentence and AI builds it.

> The app interface is currently in Chinese only.

- **Completely free**: no subscription, no ads, no sign-up, fully open source
- **TikTok / Xiaohongshu style text**: bold headlines, sticker labels, subtitles, calligraphy, handwriting — font, color and outline applied in one click
- **Device frames**: MacBook, iPhone, iPad and browser frames with real proportions
- **Blackboard**: an Excalidraw-like hand-drawn canvas for flowcharts, arrows and lines; or freeze the screen and draw on it
- **AI image editing**: say what you want (typing or voice) and AI restyles the screenshot

![100shot](docs/screenshots/cover.jpg)

## Download

Download from **[prompt2app.dev/apps/100shot](https://prompt2app.dev/en/apps/100shot/)** ([direct link](https://prompt2app.dev/downloads/100shot-0.1.4.zip)), unzip it and drag the app into Applications. Also available on [GitHub Releases](https://github.com/prompt2app/100shot/releases).

- macOS 14 or later, Apple silicon and Intel
- On first capture, allow **Screen Recording** in System Settings → Privacy & Security

## See it in action

### TikTok / Xiaohongshu style text
**Social-media ready in one click.** Bold headline, sticker label, subtitle, calligraphy, handwriting… font, color and style applied at once.

![Text themes](docs/screenshots/text-themes.png)

### Device frames
**Dress it up in one click.** MacBook, iPhone, iPad, Mac window or browser frames with real device proportions and a transparent background.

![Device frames](docs/screenshots/shells.jpg)

### Blackboard
**Draw while you explain.** Press ⌥B to freeze the screen and draw on it, or open a blank blackboard / whiteboard.

![Screen whiteboard](docs/screenshots/blackboard.png)

### AI image editing
**Say it, and it's done.** Click AI Beautify after capturing and describe what you want — a nicer background, a cover image, sharper text, a device mockup. Bring your own API key (Settings): Gemini, Alibaba Cloud Model Studio (Qwen Image), Doubao Seedream, or any OpenAI-compatible endpoint.

![AI image editing](docs/screenshots/ai.jpg)

![AI provider settings](docs/screenshots/ai-config.jpg)

### Scrolling capture
**Longer, and longer still.** Select an area, hit Auto Scroll (or scroll yourself) and 100shot stitches the whole page into one seamless image — vertically or horizontally.

![Scrolling capture](docs/screenshots/long.jpg)

### Numbered steps
**Step by step, crystal clear.** Click to drop a number and type the note right after it — perfect for tutorials and bug reports.

![Numbered steps](docs/screenshots/steps.jpg)

### Redact
**Hide what should be hidden.** Drag over phone numbers, amounts or account names to pixelate them.

![Redact](docs/screenshots/mosaic.jpg)

### Hand-drawn style: an Excalidraw-like canvas
**Like drawing on paper.** Boxes, diamonds, ellipses, lines, arrows and the pen can all switch to a sketchy style; arrows come in 6 heads (solid, open, triangle, dot, double, none); shapes can be filled and faded. Draw flowcharts and diagrams on a blank whiteboard, Excalidraw-style.

![Hand-drawn canvas](docs/screenshots/sketch-board.jpg)

On screenshots, it looks like circling things on paper:

![Hand-drawn annotations](docs/screenshots/sketch-web.jpg)

### OCR
**If you can see it, you can copy it.** Press ⌥O, select, and the text is on your clipboard — Chinese, English, Japanese and Korean, fully offline.

![OCR](docs/screenshots/ocr.jpg)

## Features

- **Capture**: region, window (click to select), full screen, magnifier and color picker; scrolling (long) screenshots with auto-scroll; screen recording (⌥V) with system audio and microphone, click highlights, trimming and GIF export; multi-window capture (Shift-click several windows; Shift-click the desktop to use your wallpaper as the backdrop); last region, fixed size, delayed capture; OCR (Chinese, English, Japanese, Korean); screenshot translation (⌥T, built-in macOS translation, offline and free, macOS 15+); pin to screen
- **Annotate**: rectangle, ellipse, diamond, arrow, line, pen, mosaic, numbered markers, text, eraser
- **Hand-drawn style** (Excalidraw-like): sketchy lines, arrowhead styles, shape fills, opacity
- **Text themes**: one click applies font, style, color and size (bold headline, sticker label, highlighter, calligraphy, handwriting…)
- **Whiteboard**: draw on a frozen screen (⌥B), or open a blank blackboard / whiteboard from the menu bar
- **Device frames**: Mac window, browser, MacBook, iPhone, iPad, transparent background by default
- **AI beautify**: describe what you want (typing or dictation) and an AI image model (Gemini, Qwen Image, Doubao Seedream or OpenAI-compatible) edits the screenshot. Bring your own API key (Settings → AI 美化)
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
| Screen recording (press again to stop) | ⌥V |
| Capture & OCR | ⌥O |
| Capture & translate | ⌥T |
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
