# ShotShot - Project Info for Coding Agents

All documentation, commit messages, and code comments must be written in English.

Tasks and planned work are tracked in GitHub Issues, not in this file.

## Build & Run

```bash
# Debug build
./scripts/build.sh debug

# Release build
./scripts/build.sh release

# Run (auto-builds if needed, with log output)
./scripts/run.sh

# Unit tests (Swift Testing, hosted in the app)
xcodebuild test -project shotshot.xcodeproj -scheme shotshot -configuration Debug CODE_SIGNING_ALLOWED=NO
```

UI tests (XCUITest) live in `shotshotUITests/` with their own `shotshotUITests` scheme. They are **not run in CI**: the Intel runners have no Metal device (SwiftUI aborts the app when the canvas draws), and the Apple Silicon runners are too congested to be useful. Run them locally before a release:

```bash
scripts/ui-test.sh
```

It drives the mouse and keyboard for about a minute, and refuses to start while a Debug ShotShot is running (XCUITest would quit it, since both share the bundle ID). macOS asks to enable Automation Mode (authentication required) on the first run.

The Debug app opens windows for them from launch arguments (`--ui-test-open-editor`, `--ui-test-open-settings`) with a generated image, so they need no Screen Recording permission. With `--ui-testing`, the editor also exposes an invisible `editor.canvas` accessibility element over the canvas whose label summarizes the editor state (annotations, selection, image size, undo/redo); `EditorInteractionUITests` aims drags at its frame and asserts on that summary.

Unit tests live in `shotshotTests/`. When hosting tests, `AppDelegate` skips menu bar and hotkey setup.

### Local end-to-end capture tests

`scripts/e2e/run.sh` exercises the real capture paths (region capture as PNG/JPEG/HEIC, window capture with and without shadow, recording to MP4 and GIF, scroll capture, and exclusion of ShotShot's own windows). It needs Screen Recording permission, so it runs only on a developer Mac, not in CI.

```bash
scripts/e2e/setup-signing.sh   # once: stable signing identity, so the permission survives rebuilds
scripts/e2e/run.sh             # build into build/DerivedData-e2e, run, print a PASS/FAIL table
scripts/e2e/run.sh --no-build  # rerun without rebuilding (e.g. right after granting permission)
scripts/e2e/run.sh --selftest  # test only the checker on generated images (no permission needed)
```

- It opens a fixture window with a known pattern (`scripts/e2e/Fixture.swift`), drives the app with Debug-only automation URLs (`shotshot-debug://capture?rect=x,y,w,h&out=/abs/path.png`, see `shotshot/App/AutomationRequest.swift`) that skip the selection overlay and the editor, and checks the files with `scripts/e2e/Check.swift`.
- The app is sandboxed, so outputs and logs go to `~/Pictures/ShotShot-e2e/<timestamp>/`.
- Scroll capture is tested in both modes (`&mode=tracking` selects the tracking one), each with the fixture scrolling itself and with real scroll-wheel events posted at the selection (`scripts/e2e/ScrollEvents.swift`), which catches overlays that swallow scrolling. The cases with events move the mouse pointer and need Accessibility permission for the terminal; without it, they are reported as SKIP.
- The auto-scroll mode (`&mode=auto`, case `scroll-capture-auto`) has ShotShot itself post the scroll events, so it needs Accessibility permission for the e2e build: add `build/DerivedData-e2e/Build/Products/Debug/ShotShot.app` in System Settings > Privacy & Security > Accessibility. It is signed with the stable "ShotShot Local Dev" identity (`setup-signing.sh`), so the permission survives rebuilds. Without it, the app reports `post-event-access-denied` and the case is SKIP. It also moves the mouse pointer.
- It refuses to run while another Debug ShotShot is running, and quits only the copy it started.

## Debug vs. distributed builds

The Debug configuration is a separate app from the distributed (Release) one, so local builds never touch the installed app's state:

| | Debug (local) | Release (distributed) |
|---|---|---|
| Bundle ID | `com.shotshot.app.debug` | `com.shotshot.app` |
| URL scheme | `shotshot-debug://` | `shotshot://` |

- Settings (UserDefaults) are separate. Unit tests additionally use their own suite, cleared on each run.
- Screen Recording permission must be granted to the Debug app separately.
- Both apps register the same default global hotkeys. While running the Debug app, quit the installed ShotShot or change the Debug app's shortcuts in its own Settings.

## CI

- `.github/workflows/ci.yml` runs SwiftLint (`--strict`, on `ubuntu-24.04`, whose libxml2 the SwiftLint Linux binary needs) and `xcodebuild test` (on `macos-15-intel`) for every pull request and push to `main`.
- Tool versions are pinned so CI and local runs match:
  - SwiftLint: `mise.toml` (`mise install`, then run `swiftlint` locally)
  - Xcode: selected explicitly in the workflows (`xcode-select`). Bump it in `ci.yml` and `release.yml` together.
  - GitHub Actions: pinned to commit SHAs (managed with `pinact`, also in `mise.toml`)

## Debugging

### Crash Logs

macOS crash logs are saved at:
```bash
~/Library/Logs/DiagnosticReports/
```

Show the latest ShotShot crash log:
```bash
cat ~/Library/Logs/DiagnosticReports/$(ls -t ~/Library/Logs/DiagnosticReports/ | grep -i shotshot | head -1)
```

When launched via `./scripts/run.sh`, crash logs are displayed automatically.

### App Logs

Running via `./scripts/run.sh` saves log files to `./logs/` and follows them on the console. The script launches the app with `open` (LaunchServices), not as a child of the shell, so permissions such as Screen Recording apply to the Debug app itself, not to the terminal. It refuses to start while that build is already running; Ctrl-C stops following the log but leaves the app running.

`print()` may not produce output in macOS GUI apps. Use `NSLog()` for important logs.

## Tech Stack

- Swift 6 (strict concurrency)
- SwiftUI + AppKit
- ScreenCaptureKit (screen capture & recording)
- AVFoundation (video recording & export)
- macOS 15.0+

## Architecture

```
shotshot/
├── App/             # Entry point, AppDelegate
├── Features/
│   ├── Capture/     # Screen capture, region selection UI
│   ├── Editor/      # Editor window
│   ├── Annotations/ # Arrow, rectangle, text, mosaic tools
│   ├── MenuBar/     # Menu bar integration
│   ├── Recording/   # Screen recording (SCStream + AVAssetWriter)
│   ├── ScrollCapture/ # Scrolling screenshot capture and image stitching
│   └── Settings/    # Settings view
├── Models/          # Data models
├── Services/        # Clipboard, image export, video export, hotkey
└── Resources/       # Assets, Info.plist
```

## Notes

- `@MainActor` is used extensively. Be careful with Swift 6 concurrency restrictions.
- NSWindow uses `isReleasedWhenClosed = false` for ARC-based lifecycle management.
- NotificationCenter closure-based observers must have their tokens stored and removed.
- Do not subclass NSWindow with custom designated initializers (use composition instead).
- `closeOverlayWindows()` must always be called via `defer` to prevent overlay windows from getting stuck on cancel.

## Localization Guidelines

- Base language is English. All user-facing strings must be defined in `shotshot/Resources/en.lproj/Localizable.strings` and translated in `shotshot/Resources/ja.lproj/Localizable.strings`.
- Do not hardcode user-facing strings in code. Use localization keys.
- SwiftUI: `Text("key")`, `Label("key", systemImage: ...)`, `Button("key")`
- AppKit/Foundation: `NSLocalizedString("key", comment: "")`
- For formatted strings, use `String.localizedStringWithFormat` with a localized format string.
- Localize usage descriptions via `InfoPlist.strings` in `en.lproj` and `ja.lproj`.

