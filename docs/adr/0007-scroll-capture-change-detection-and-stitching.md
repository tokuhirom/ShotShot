# ADR 0007: Scroll capture by change detection and image stitching

## Status

Superseded by [ADR 0011](0011-scroll-capture-by-continuous-tracking.md) and [ADR 0012](0012-scroll-capture-by-auto-scroll.md). The comparison in #131 kept both of those modes, and this one was removed (`ScrollCaptureManager`, `ScrollDetector` and `ImageStitcher`, with their tests). Its shortcut (⌃⇧7) went to the tracking mode.

## Context

Users want to capture content taller than the screen (long web pages, chat logs). macOS has no public API to capture a scrolled view's full content from another app, and ShotShot does not control the scrolling app.

Options:
1. Ask the target app to render its full content: not possible for arbitrary apps
2. Scroll programmatically (synthetic scroll events) and capture after each step: needs Accessibility permission and behaves differently per app
3. Let the user scroll, capture frames whenever the region changes, and stitch the frames by detecting their vertical overlap

## Decision

Use option 3.

- `ScrollDetector` captures the selected region every 100 ms and compares it with the last reference frame. A difference above 3% (with a 200 ms cooldown) counts as a scroll and triggers a capture.
- `ImageStitcher` finds the overlap between consecutive frames by comparing the bottom rows of one frame with the top rows of the next (sampled every 4th pixel and every 2nd row, a ±25 per-channel tolerance), with a coarse search in 5 px steps and a ±4 px refinement. The whole height is searched, so frames scrolled by only a few pixels are recognized.
- Frames that are (nearly) identical, or overlap by 90% or more, are treated as duplicates and skipped.
- All of ShotShot's windows are excluded from both the detection and the captured frames.

The algorithm was described in detail in `docs/scrolling_screenshot.md`, removed with the implementation.

## Consequences

### Positive
- Works with any app and needs only Screen Recording permission
- The user controls the scroll speed and where to stop

### Negative
- Accuracy depends on the content: large uniform areas, animations or sticky headers can produce wrong overlaps
- Scrolling too fast between two detections can leave gaps
- The feature is labeled Experimental until accuracy is good enough (#70)

### Testing
`shotshotTests/ImageStitcherTests.swift` checks stitching with synthetic block-noise images: exact reconstruction, small overlaps, tiny scrolls and duplicates.
