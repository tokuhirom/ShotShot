# Changelog

## [v2027.102.0](https://github.com/tokuhirom/ShotShot/compare/v2026.1227.1...v2027.102.0) - 2027-01-02
- Let scrolling reach the app under a scroll capture by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/129
- Add an experimental scroll capture that tracks the page by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/132
- Add auto-scroll scroll capture (experimental) by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/133
- Remove the original scroll capture; ⌃⇧7 tracking, ⌃⇧8 auto-scroll by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/134
- Fix seams in auto-scroll capture of a whole window by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/135
- Don't end auto-scroll when only the sides of the frame changed by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/136
- Make a recording of a still screen last until it was stopped by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/137
- Honor "Also copy to clipboard when saving"; show Copy only when Done doesn't copy by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/138
- Fix the text tool's editing field: outline, caret, position, Esc by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/139
- Crop to exactly the chosen area when the canvas grew around annotations by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/140

## [v2026.1227.1](https://github.com/tokuhirom/ShotShot/compare/v2026.1227.0...v2026.1227.1) - 2026-12-27
- Show the app version, and stamp releases with the tag's version by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/122
- Move unusable save folders to ~/Pictures/ShotShot by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/124
- Show an alert when the save folder can't be opened by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/125
- Relax the stitching speed bound in tests to 10 s by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/127
- Show Copy and Save As buttons in the editor by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/126
- Don't lose the last scroll in scroll capture by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/128

## [v2026.1226.2](https://github.com/tokuhirom/ShotShot/compare/v2026.1226.1...v2026.1226.2) - 2026-12-26
- Handle static header and footer rows in scroll capture stitching by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/120

## [v2026.1226.1](https://github.com/tokuhirom/ShotShot/compare/v2026.1226.0...v2026.1226.1) - 2026-12-26
- Remove duplicated and phantom sections from CHANGELOG.md by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/76
- Make AGENTS.md canonical, drop the task list, sync architecture by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/77
- Add a unit test target and run tests in CI by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/78
- Cap the editor undo stack at 50 states by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/79
- Add annotation rendering tests; fix exported text position by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/82
- Fix scroll capture dropping small overlaps and duplicating tiny scrolls by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/87
- Keep unit tests from changing the developer's own settings by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/88
- CI: run lint on Linux, cancel outdated PR runs, document tool pinning by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/89
- Add ADRs for scroll capture, recording, tests and Debug build identity by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/91
- Record real MP4 files with H.264 by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/92
- Give the Debug build its own bundle ID and URL scheme by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/90
- Add XCUITest smoke tests and run them in CI by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/94
- Support JPEG/HEIC output, a quality setting and filename templates by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/93
- Make GIF frame rate and size configurable by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/96
- Show the configured capture hotkey in the menu bar by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/75
- Exclude all of ShotShot's windows from every capture path by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/85
- Add a numbered step marker annotation tool by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/86
- Register all four shortcuts as configurable global hotkeys by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/80
- Add line, ellipse and highlight annotation tools by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/99
- Launch the app with open in run.sh by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/98
- Tell the user when saving a capture fails by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/101
- Fix scroll detection comparing alpha instead of blue by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/100
- Split the editor's canvas and view model into smaller units by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/102
- Capture a clicked window by itself with shadow and rounded corners by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/104
- Add an option to show mouse clicks in recordings by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/105
- Test hotkey validation, the key map and modifier conversion by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/106
- Add UI tests for editor mouse interactions by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/107
- Add a local end-to-end harness for the real capture paths by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/109
- Fix editor interaction UI tests on CI by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/108
- Fix setup-signing.sh exiting silently while creating the identity by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/110
- Keep access to the chosen save folder across launches by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/111
- Capture in sRGB and keep window shadows at full size by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/112
- Turn window capture shadows off by default by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/113
- Make scroll-capture stitching fast by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/115
- Snap capture selections to the pixel grid by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/114
- Let clicks through the recording indicator by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/116
- Run UI tests locally only, and release from an Intel runner by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/117
- Remove the "Show mouse clicks" recording option by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/119

## [v2026.1226.0](https://github.com/tokuhirom/ShotShot/compare/v2026.1219.0...v2026.1226.0) - 2026-12-26
- Publish releases only after all assets are attached (Immutable Releases) by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/55
- Make signing and notarization testable and report why they fail by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/57
- Run CI on Intel macOS runners by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/59
- Add AccentColor to the asset catalog by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/58

## [v2026.1219.0](https://github.com/tokuhirom/ShotShot/compare/v2026.610.1...v2026.1219.0) - 2026-12-19
- Run tagpr with GITHUB_TOKEN instead of a GitHub App by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/52

## [v2026.610.1](https://github.com/tokuhirom/ShotShot/compare/v2026.610.0...v2026.610.1) - 2026-06-10
- Fix: exclude ShotShot's own windows from screenshot capture by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/49
- Update GitHub Actions to Node.js 24 compatible versions by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/51

## [v2026.610.0](https://github.com/tokuhirom/ShotShot/compare/v2026.304.0...v2026.610.0) - 2026-06-10
- Add launch at login setting by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/47

## [v2026.304.0](https://github.com/tokuhirom/ShotShot/compare/v2026.225.0...v2026.304.0) - 2026-03-04
- Add URL scheme support for deep linking by @statditto in https://github.com/tokuhirom/ShotShot/pull/45

## [v2026.225.0](https://github.com/tokuhirom/ShotShot/compare/v0.4.0...v2026.225.0) - 2026-02-25
- Fix SelectionOverlayWindow remaining and blocking mouse events by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/35
- Update tagpr and dependent actions to latest versions, enable calver by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/37
- Save screenshot immediately after capture, overwrite on Done by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/34
- Fix window highlight showing occluded background windows by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/38
- Fix window highlight showing wrong window when occluded by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/39
- fix tagpr calver format by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/40

## [v0.4.0](https://github.com/tokuhirom/ShotShot/compare/v0.3.1...v0.4.0) - 2026-02-14
- Add app icon using camera.viewfinder SF Symbol by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/32

## [v0.3.1](https://github.com/tokuhirom/ShotShot/compare/v0.3.0...v0.3.1) - 2026-02-14
- Fix notarization issues: disable base entitlements and add timestamp by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/30

## [v0.2.2](https://github.com/tokuhirom/ShotShot/compare/v0.2.1...v0.2.2) - 2026-02-14
- Add detailed notarization logging to debug stapling failure by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/27

## [v0.2.1](https://github.com/tokuhirom/ShotShot/compare/v0.2.0...v0.2.1) - 2026-02-14
- Fix notarization stapling by adding wait time by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/25

## [v0.2.0](https://github.com/tokuhirom/ShotShot/compare/v0.1.0...v0.2.0) - 2026-02-13
- Fix code signing conflict by setting CODE_SIGN_STYLE to Manual by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/23

## [v0.1.0](https://github.com/tokuhirom/ShotShot/compare/v0.0.1...v0.1.0) - 2026-02-13
- Add code signing and notarization to release workflow by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/21

## [v0.0.1](https://github.com/tokuhirom/ShotShot/commits/v0.0.1) - 2026-02-12
- fix: selection area showing gray tint instead of original colors by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/2
- Add GitHub Actions CI workflow by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/1
- fix: orphan window appearing after video save dialog by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/3
- fix: replace Japanese comment with English by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/5
- fix: ensure recording indicator badge is visible for narrow selections by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/6
- fix: exclude recording indicator window from screen capture by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/7
- fix: set BGRA pixel format for screen recording by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/8
- fix: use logical size instead of physical pixels for recording by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/9
- Add scroll capture feature (experimental) by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/11
- Update README with scroll capture feature by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/12
- Add SwiftLint with CI integration by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/13
- i18n by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/14
- feat: zoom in/zoom out by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/15
- Fix selection overlay appearing in screenshots by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/17
- Set up tagpr and automated release build by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/19
- Fix crop coordinates when zoomed by @tokuhirom in https://github.com/tokuhirom/ShotShot/pull/18
