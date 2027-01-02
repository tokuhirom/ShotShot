# ShotShot

A screenshot & screen recording tool for macOS. Capture a selected region, annotate with arrows, shapes, highlights, text, numbered steps, and mosaic, or record your screen as MP4/GIF.

![ShotShot](image.png)

## Features

### Screenshot Capture
- **Menu bar app**: Lives in the menu bar (no Dock icon)
- **Global hotkeys**: Capture, timer capture, recording, and scroll capture each have a global shortcut, configurable in Settings
- **Timer capture**: 3-second countdown mode via `⌃⇧5`
- **Region selection**: Powered by ScreenCaptureKit
- **Retina support**: Full high-DPI display support

### Scroll Capture (Experimental)
Capture an area taller than the screen as a single image. There are two modes, each suited to different pages ([#131](https://github.com/tokuhirom/ShotShot/issues/131)):
- **Tracking** (`⌃⇧7`): you scroll, and ShotShot follows the page continuously. The badge shows the height captured so far, and tells you when it loses the position so you can scroll back a little
- **Auto-scroll** (`⌃⇧8`): ShotShot scrolls the page for you, one step at a time, until its end. It needs the Accessibility permission to send scroll events, and moves the mouse pointer while it runs

### Screen Recording
- **Record selected region**: Choose any area of the screen to record via `⌃⇧6`
- **Recording indicator**: Red border with REC badge, elapsed time, and stop button
- **Save as MP4 or GIF**: Choose format in the save dialog
- **Stop recording**: Press Escape, click the stop button, or use the menu bar

### Annotation Tools
- **Select**: Select, move, and resize annotations
- **Crop**: Trim unwanted areas from the image
- **Arrow**: Customizable color and thickness with white outline
- **Rectangle**: Toggle rounded/sharp corners, customizable color and thickness
- **Ellipse** / **Line**: Customizable color and thickness with white outline
- **Highlight**: Translucent marker over text, which stays readable
- **Text**: Adjustable font size and color with white outline
- **Step Number**: Numbered markers (1, 2, 3, …) for step-by-step guides
- **Mosaic**: Pixelate or blur selected areas

### Editing
- **Undo/Redo**: Full undo and redo support
- **Persistent settings**: Tool, color, thickness, and font size are restored on next launch

### Output
- **Image export**: PNG format, default location `~/Pictures/ShotShot/`
- **Clipboard copy**: Done also copies the image to the clipboard (Settings > "Also copy to clipboard when saving", on by default). When it is off, the editor shows a Copy button instead
- **Video export**: MP4 (H.264) or GIF format

## Keyboard Shortcuts

Global shortcuts (⌃⇧4–⌃⇧8) are defaults and can be changed in Settings → Shortcuts.

| Shortcut | Action |
|----------|--------|
| ⌃⇧4 | Take screenshot |
| ⌃⇧5 | Take screenshot with 3s timer |
| ⌃⇧6 | Record screen / stop recording |
| ⌃⇧7 | Scroll capture (tracking) |
| ⌃⇧8 | Scroll capture (auto-scroll) |
| ⌘Z | Undo |
| ⇧⌘Z | Redo |
| ⌘S | Save as |
| ⌘C | Copy to clipboard |
| ⌘V | Open image from clipboard |
| Delete | Delete selected annotation |
| Escape | Cancel capture / Stop recording |

## Requirements

- macOS 15.0+
- Xcode 16.0+
- Swift 6

## Installation

Download `ShotShot.zip` from the [latest release](https://github.com/tokuhirom/ShotShot/releases/latest), unzip it, and move `ShotShot.app` to `/Applications`. Released builds are signed with a Developer ID and notarized by Apple.

### Build

```bash
# Debug build
./scripts/build.sh debug

# Release build
./scripts/build.sh release
```

### Run

```bash
# Launch the latest build (auto-builds if needed)
./scripts/run.sh
```

## Usage

### Screenshots

1. Launch the app — a camera icon appears in the menu bar
2. Press `⌃⇧4` or select "Take Screenshot" from the menu
3. Drag to select the region you want to capture
4. The editor window opens — add annotations as needed
5. Click "Done" to save (and copy to the clipboard, unless that is turned off in Settings)

### Scroll Capture

1. Press `⌃⇧7` or select "Scroll Capture (Tracking)" from the menu
2. Drag to select the region you want to capture
3. Scroll the content — the page is followed as you scroll
4. Press "Done" or Enter to finish
5. The stitched image opens in the editor

With `⌃⇧8` or "Scroll Capture (Auto-scroll)", ShotShot scrolls the content itself after step 2 and finishes at the end of the page. Leave the mouse alone meanwhile; press Enter to finish early or Escape to cancel.

### Screen Recording

1. Press `⌃⇧6` or select "Record Screen" from the menu
2. Drag to select the region you want to record
3. A red border with a REC badge appears around the selected area
4. Press Escape, click the stop button, or select "Stop Recording" from the menu
5. Choose the save location and format (MP4 or GIF)

### Open Image from Clipboard

Press `⌘V` while the editor window is active to open an image from the clipboard in a new window.

### Settings

Select "Settings" from the menu to configure:
- Image save location
- Global hotkey

## Permissions

This app requires the following permission:

- **Screen Recording**: Required for capturing screenshots and recording the screen

You will be prompted to grant access in System Settings on first launch.

## License

MIT License
