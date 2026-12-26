# ADR 0008: Screen recording with SCStream and AVAssetWriter, GIF by frame sampling

## Status

Accepted

## Context

ShotShot records a selected screen region and saves it as MP4 or GIF.

Options for capturing frames:
1. `AVCaptureScreenInput`: deprecated in favor of ScreenCaptureKit
2. `CGDisplayStream`: deprecated
3. ScreenCaptureKit `SCStream`: current API, already used for screenshots (ADR 0002), supports excluding windows and a source rect

Options for GIF:
1. Encode GIF frames live while recording
2. Record a video first and convert it afterwards

## Decision

- Capture with `SCStream`, limited to the selected `sourceRect` at 30 fps, with the cursor shown. ShotShot's own windows, including the REC indicator, are excluded.
- Write frames with `AVAssetWriter` (H.264) to a temporary movie file.
- When recording stops, show a save panel with a format choice:
  - MP4: move the temporary file into place
  - GIF: sample frames from the movie with `AVAssetImageGenerator` at 10 fps, scaled to at most 640 px wide, and write them with `CGImageDestination`

## Consequences

### Positive
- One capture pipeline for both formats; the format can be chosen after recording
- GIF size stays reasonable (10 fps, 640 px), which suits sharing in chats and issues
- Live recording keeps a fixed cost regardless of the chosen output format

### Negative
- GIF export runs after recording and takes time for long recordings
- GIF frame rate and width are fixed (configurable settings are tracked in #71)
- No audio yet (#71)
