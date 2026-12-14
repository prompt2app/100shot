<p align="center"><img src="icon/icon_1024.png" width="128" alt="100shot"></p>

<h1 align="center">100shot</h1>

<p align="center">A completely free screenshot tool for Mac: TikTok / Xiaohongshu style text in one click, device frames, a blackboard to draw on, and one-sentence AI image editing</p>

<p align="center"><a href="https://prompt2app.dev/en/apps/100shot/">Download</a> · <a href="https://prompt2app.dev/en/apps/100shot/">Website</a></p>

<p align="center"><a href="README.md">简体中文</a> | English</p>

---

> Generated online with **[Prompt2App](https://prompt2app.dev)** — describe the app you want in one sentence and AI builds it.

> The app interface is available in English, Japanese and Simplified Chinese (follows your system language; change it in Settings → General).

- **Completely free**: no subscription, no ads, no sign-up, fully open source
- **TikTok / Xiaohongshu style text**: bold headlines, sticker labels, subtitles, calligraphy, handwriting — font, color and outline applied in one click
- **Device frames**: MacBook, iPhone, iPad and browser frames with real proportions
- **Blackboard**: an Excalidraw-like hand-drawn canvas for flowcharts, arrows and lines; or freeze the screen and draw on it
- **AI image editing**: say what you want (typing or voice) and AI restyles the screenshot
- **AI layer splitting**: turn subjects into draggable layers; with Gemini, try separating poster text, icons and decorations

![100shot](docs/screenshots/cover.jpg)

## Download

Download from **[prompt2app.dev/apps/100shot](https://prompt2app.dev/en/apps/100shot/)** ([direct link](https://prompt2app.dev/downloads/100shot-0.1.10.zip)), unzip it and drag the app into Applications. Also available on [GitHub Releases](https://github.com/prompt2app/100shot/releases).

- macOS 14 or later, Apple silicon and Intel
- On first capture, allow **Screen Recording** in System Settings → Privacy & Security

## How to use

### TikTok / Xiaohongshu style text
**Viral-style headlines in one click.** `⌥A` `Aa`

![TikTok / Xiaohongshu style text](docs/screenshots/text-themes.png)

Pick a theme — viral headline, Xiaohongshu, TikTok subtitle, calligraphy, handwritten note and more — and font, outline, color and size are set in one go, ready to post.

1. Click Aa, then click on the image to start typing
2. Shift+Return for a new line, Return to finish
3. The theme you pick becomes the default next time

### AI image editing — just say it
**Say one sentence, and the image is done.** `⌥A` `AI`

![AI image editing — just say it](docs/screenshots/ai.jpg)

![AI image editing — just say it](docs/screenshots/ai-config.jpg)

Type or say what you want: a nicer background, a cover image, sharper text, or a device mockup. Works with Gemini, Alibaba Qwen Image, Doubao Seedream and OpenAI-compatible APIs.

1. First time, click the gear and enter your own API key — it stays on your Mac
2. Generate 1–4 images, compare each with the original, then copy, save or pin it. Each image is a separate request billed by your provider.
3. To preview different interiors, choose “打开图片做 AI 美化…” in the menu bar and select a room photo. The “装修风格” preset defaults to four separate renders: modern minimal, natural wood, soft cream and French-inspired.

### AI layer splitting

![The poster canvas on the left and thumbnails for the title, subtitle, logo, decoration and background on the right](docs/screenshots/ai-layers.jpg)

The sidebar shows how many layers were found, with a name and thumbnail for each. The example shows four movable layers and one fixed background.

1. Press `⌥A`, select an area, then choose **AI → 拆分图层 (Split Layers)**. No need to generate an edited image first. For an existing photo, open it from the menu bar with “打开图片做 AI 美化…” and choose “拆图层”.
2. Use foreground splitting for people and objects, or try design element splitting for posters with Gemini.
3. Select a layer in the sidebar or click it on the canvas. Drag it, reset its position if needed, then save the composite.

Text layers can be moved but not retyped. Filling the background calls your configured AI provider and may incur charges.

### Blackboard and screen drawing
**Draw while you explain — the key point stands out.** `⌥B`

![Blackboard and screen drawing](docs/screenshots/blackboard.png)

Freeze the screen and draw right on it to point things out while explaining or recording. A blank blackboard or whiteboard is also in the menu bar.

1. Return copies when you're done, Esc quits

### A hand-drawn board like Excalidraw
**Just draw — it comes out hand-drawn.** `Hand-drawn`

![A hand-drawn board like Excalidraw](docs/screenshots/sketch-board.jpg)

Tick “Hand-drawn” and rectangles, ellipses, diamonds, arrows and lines all get a sketchy look. Arrows come in 6 styles and shapes can be filled and made translucent — great for flowcharts.

1. Drag the eraser over anything to remove it

### Capture and annotate
**Select, mark it up, press Return to copy.** `⌥A`

![Capture and annotate](docs/screenshots/sketch-web.jpg)

Move the pointer over an app to highlight the frontmost window under it. The toolbar has shapes, arrows, pen, text, mosaic, numbers and an eraser.

1. Press ⌥A to start; click to lock the highlighted window, or drag to select any area
2. The shape button switches between rectangle, ellipse and diamond; fill can be none, light or solid
3. Choose the “Line” arrow style to draw a straight line
4. Return copies, ⌘S saves, ⌘Z undoes, Esc quits

### Numbered steps
**Step one, step two — crystal clear.** `⌥A` `Number`

![Numbered steps](docs/screenshots/steps.jpg)

Click to drop a number — it counts up automatically. Tick “With text” to type a note right next to it.

1. 5 number styles to choose from
2. Perfect for tutorials and feature requests

### Scrolling screenshots
**Longer, and longer still.** `⌥L`

![Scrolling screenshots](docs/screenshots/long.jpg)

Select the area, then hit Auto Scroll or scroll yourself — it stitches as you go into one full-page image, vertically or horizontally.

1. Works even with animations and floating buttons on the page
2. If you scroll back, it tells you how to continue

### Screen recording
**Select an area to record, share it as soon as you stop.** `⌥V`

![Screen recording](docs/screenshots/record.jpg)

![Screen recording](docs/screenshots/record-preview.jpg)

Select an area and recording starts, with system audio, microphone and click highlights. Press ⌥V again or click Stop to finish and the preview opens right away.

1. Press ⌥V and select an area — recording starts right away
2. In the preview you can trim the ends and export a GIF
3. Copy and paste it straight into a chat
4. Microphone needs macOS 15 or later; turn it on in Settings

### Multi-window capture
**Hold Shift to capture several windows at once.** `⌥A` `Shift+click`

![Multi-window capture](docs/screenshots/multi-window.jpg)

After starting a capture, hold Shift and click windows one by one to combine them into one image, each with rounded corners and a shadow; Shift-click the desktop to use your wallpaper as the backdrop.

1. Press ⌥A to start capturing
2. Hold Shift and click each window; click again to deselect
3. Shift +click the desktop to use your wallpaper as the backdrop
4. Click Done below to copy — or save, add a frame, or pin it

### Device frames
**Add a device frame and it's ready to show off.** `⌥R`

![Device frames](docs/screenshots/shells.jpg)

Wrap your screenshot in a Mac window, browser, MacBook, iPhone or iPad frame in one click, at real proportions, with a transparent background by default.

1. Or choose More → Device frame after capturing

### OCR and translation
**Copy the text out of an image, and translate it.** `⌥O` `⌥T`

![OCR and translation](docs/screenshots/ocr.jpg)

OCR supports Chinese, English, Japanese and Korean; translation uses the built-in macOS translator — offline, free, no key.

1. Translate and OCR buttons are also on the toolbar
2. Translation needs macOS 15 or later

### Redaction
**Hide sensitive info with a single drag.** `⌥A` `Mosaic`

![Redaction](docs/screenshots/mosaic.jpg)

Pick the mosaic tool and drag over phone numbers, amounts or anything sensitive to hide it.

1. Three sizes; ⌘Z to undo

## More handy features

| Feature | How | Shortcut |
|---|---|---|
| Open right after capturing | After selecting an area, double-press ⌥ to save the image and open it in the app you chose in Settings to keep editing. | `Double-press ⌥` |
| Color picker | The magnifier shows the color under the cursor while capturing; press C to copy it. | `⌥A` `C` |
| Delayed capture | For menus or tooltips that vanish when you move the mouse, use delayed capture — it grabs the full screen when the countdown ends. | `⌥D` |
| Rounded corners and shadow | Adjust corner radius and shadow at the top of the capture screen; shadow size and color are in Settings. | `⌥A` |
| Pin to screen | Pin a screenshot above all windows — handy as a reference while coding or filling in forms. | `⌥A` `Pin to screen` |
| Last region and fixed size | ⌥X captures the last region, ⌥G a preset size, and ⌥Z the window under the cursor. | `⌥X` `⌥G` `⌥Z` |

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
