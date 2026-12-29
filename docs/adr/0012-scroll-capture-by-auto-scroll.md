# ADR 0012: Scroll capture by auto-scrolling (experimental)

## Status

Experimental. Added as "Scroll Capture (Auto-scroll)" next to the scroll capture of ADR 0007 and the tracking mode of ADR 0011, to be compared on real pages (#131). The comparison kept this mode and the tracking mode, and removed the one of ADR 0007. This mode has its own global shortcut, ⌃⇧8 by default.

## Context

The other modes let the user scroll and have to work out afterwards how far the page moved. A trackpad flick moves an unknown, irregular amount, sometimes more than the selection, and on repetitive pages several offsets look equally good. ADR 0011 makes the measurement robust and admits when it cannot place a frame; this mode avoids the guessing instead, by doing the scrolling itself.

## Decision

ShotShot scrolls the app under the selection by posting scroll-wheel events, one fixed step at a time (`AutoScrollCaptureManager`).

- **Step**: 70% of the selection height, in points, posted at the center of the selection as pixel-unit scroll-wheel events of at most 40 pt each, 8 ms apart, like a trackpad gesture. The 30% overlap is what verifies the offset.
- **Pointer**: the window server delivers scroll events to the window under the pointer, so the pointer is moved to the center of the selection before every step (in case the user moved it), with a mouse-moved event for apps that route scrolling by hover. It is moved back where it was when the capture ends. The user should not move the mouse meanwhile; Esc cancels, Enter or Done keeps what was captured.
- **Settling** (`AutoScrollSettleDetector`): after a step, the selection is captured every ~50 ms. It has settled when two consecutive captures are the same and differ from the frame before the step. Captures that still equal that frame may only mean the app has not reacted yet; they mean "nothing moved" only after 0.6 s. After 2 s the latest capture is used anyway (an animation that never stops).
- **Offset** (`AutoScrollOffsetFinder`): the mean pixel difference of the overlap is computed for the offsets within an eighth of the posted step (at least 8 px) first; only when none of them matches are all offsets tried, for an app that scrolls a different amount (smooth scrolling, its own line height) and for the end of the page, where it moves less. Among equally good offsets the one closest to the posted step wins, which resolves blank and repetitive pages that a step-agnostic estimator must reject. If nothing matches, the frame is kept at the posted step.
- **Static bands** (`AutoScrollTracker`): rows at the top and bottom that do not change between two frames that differ are a header and footer, as in #120. They are left out of the offset search and appear once in the result.
- **End**: a step after which the frame is the same as before (or changed without moving, e.g. a video) is the end of the page. Also Done/Enter, Esc (cancel), 100 steps or a result of 30,000 px.
- **Composition** (`AutoScrollComposer`): the first frame without the footer, then from each later frame the rows it newly revealed above the footer, then the footer of the last frame.
- **Permission**: posting events needs the user's approval, shown in System Settings > Privacy & Security > Accessibility. It is a separate, narrower privilege (`PostEvent` in TCC) than full accessibility access, and it is compatible with the App Sandbox without any entitlement ([Apple Developer Forums, thread 789896](https://developer.apple.com/forums/thread/789896)). ShotShot checks it with `CGPreflightPostEventAccess` before the selection; when it is missing it calls `CGRequestPostEventAccess` (which lists ShotShot in the settings) and explains in an alert with a button that opens the Accessibility settings.

`ScrollShiftEstimator` of ADR 0011 is not used: it rates every shift without knowing the expected one and rejects ambiguous ones, while here the posted step is the strongest hint there is. The analysis works on plain sampled pixels so unit tests can use generated frames.

## Consequences

### Positive
- The scroll amount is known, so stitching is close to deterministic, also on repetitive pages and with large steps
- No overlap is lost to fast flicks, and the user does not have to scroll at all

### Negative
- Needs a second permission (Accessibility), on top of Screen Recording
- Takes over the pointer while it runs
- Apps that ignore synthetic scroll events, or scroll something else under the center of the selection (a nested scroll view), do not work
- Lazily loaded content that appears after the screen settled is not waited for, and infinite pages only stop at the limits
- Content that keeps changing (videos, ads) inside the selection makes every step wait for the 2 s timeout

### Testing
`shotshotTests/AutoScrollAnalysisTests.swift` covers settling, end-of-page detection, the offset search around the expected step, and composition of generated frames with static bands and an app that scrolls less than asked. `scripts/e2e/run.sh` runs the mode on the fixture (`scroll-capture-auto`) when the e2e build has the Accessibility permission, and reports SKIP otherwise.
