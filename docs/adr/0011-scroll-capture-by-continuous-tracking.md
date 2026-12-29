# ADR 0011: Scroll capture by continuous tracking (experimental)

## Status

Experimental. Added next to the scroll capture of ADR 0007 as "Scroll Capture (Tracking)", to be compared on real pages (#131). The comparison kept this mode and the auto-scroll mode of ADR 0012, and removed the one of ADR 0007. This mode took over its hotkey action and default shortcut (⌃⇧7), so a shortcut users had customized for it carries over.

## Context

The scroll capture of ADR 0007 takes a frame when enough of the region has changed, and stitches all frames at the end by the overlap of each with the one before. On real pages this loses or repeats rows:

- A scroll by less than 10% of the height counts as a duplicate, but the next frame is compared with the dropped one. Slow scrolling, and the end of every flick, loses rows.
- Two captures are at least 0.3 s apart, so a fast scroll leaves no overlap. The best similarity is still accepted when it is above 65%, which the background of most pages reaches at any position.
- Sidebars, videos and scrolling back are not told apart from scrolling down.
- Problems only show in the finished image, when it is too late to do anything about them.

## Decision

Follow the position of the region on the page while the user scrolls, and prefer admitting that it is unknown over guessing.

- **Capture** (`ScrollTrackingManager`, `ScrollTrackingStream`): `SCStream` at up to 30 fps. Frames are placed one after the other as they arrive. A few wait in the stream's queue when one takes longer.
- **Shift between two frames** (`ScrollShiftEstimator`): only structure that changed between the frames counts, that is, outlines of letters, icons and photo details. Blank areas would fit anywhere, and sticky headers and sidebars fit a shift of zero. All shifts in both directions are rated with a few numbers per row, and the best ones are checked sample by sample in tiles. A shift needs enough agreeing tiles, and evidence against every other candidate. Otherwise there is no result.
- **Position** (`ScrollPageTracker`): a frame is compared with the last one that was placed and moved clearly, never with one that could not be placed. So slow scrolling is measured, not dropped, and after a scroll that was too fast the user can scroll back until the page is recognized.
- **Rows** are added only below those already taken, so scrolling back repeats nothing. They are taken from the inner part of a frame, not from its bottom edge: lazily loaded content has had a moment to appear, and floating elements at the edges stay out. The rest comes from the frame that got furthest down. An empty area revealed by the bounce at the end of a page is left out.
- **Feedback**: the badge shows the height so far. After four frames in a row without a position it asks the user to scroll back a little, and the border turns orange. If the capture ends like that, the editor says that the end may be missing.

The matching works on plain pixel buffers, without ScreenCaptureKit, so the unit tests can scroll generated pages.

The code was written from scratch for ShotShot and adds no dependencies.

## Consequences

### Positive
- Slow scrolling, flicks, scrolling back and sidebars no longer break the image
- A page that cannot be matched is reported while the user can still do something about it
- Still needs only the Screen Recording permission

### Negative
- Rows that look exactly the same (an empty table) cannot be placed. The capture stops growing there and says so.
- Two consecutive frames must share at least a fifth of the scrolling rows. At 30 fps and 600 pt that is about 14,000 pt/s, if every frame is placed in time.
- Every frame is compared, so it uses more CPU while scrolling. On a very large region frames may be dropped, which lowers the speed limit.
- A sidebar does not disturb the matching, but it is still repeated in the image
- Horizontal scrolling and content that changes its width are not supported

### Testing
`shotshotTests/ScrollPageTrackerTests.swift` scrolls generated pages: slow, by single pixels, in decelerating flicks, back and forth, without overlap, with a header and footer, a sidebar and a video, over similar and identical table rows and mostly empty pages, and past the end. `scripts/e2e/run.sh` runs the mode on a real window.
