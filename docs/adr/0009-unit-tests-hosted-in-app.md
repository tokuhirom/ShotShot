# ADR 0009: Unit tests with Swift Testing, hosted in the app

## Status

Accepted

## Context

ShotShot had no automated tests, so CI only checked that the app builds and passes lint. Most logic lives in the app target (there is no separate framework), and much of it depends on AppKit types (`NSImage`, `NSColor`, `NSFont`).

Options:
1. Move testable logic into a Swift package or framework and test that
2. Add a unit test bundle hosted in the app (`TEST_HOST`) and use `@testable import ShotShot`
3. UI tests only

## Decision

Use option 2 with Swift Testing (`import Testing`).

- Target `shotshotTests`, run by the shared `shotshot` scheme's Test action and by CI (`xcodebuild test`).
- When hosting tests, the app skips menu bar and global hotkey setup (`AppSettings.isRunningTests`), and `AppSettings` uses a separate, freshly cleared defaults suite so tests never change real settings.
- Rendering is tested by drawing into offscreen `CGContext`s and checking pixels, which needs no Screen Recording permission and runs on CI.

## Consequences

### Positive
- No restructuring was needed to start testing
- Logic, rendering and image processing are covered on every pull request
- Tests found real bugs: exported text was offset from the preview, and scroll capture dropped small overlaps

### Negative
- Tests launch the app process, which is slower than a pure unit test bundle
- Flows that need Screen Recording permission (capture, recording) cannot run on hosted CI. See #81 for the broader test automation plan.
