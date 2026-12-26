# ADR 0010: Separate identity for Debug builds

## Status

Accepted

## Context

Local Debug builds used the same bundle ID (`com.shotshot.app`) and URL scheme (`shotshot://`) as the distributed app. Running a Debug build therefore:
- read and wrote the installed app's settings
- shared its Screen Recording permission entry
- competed with it for `shotshot://` URLs

## Decision

The Debug configuration uses its own identity:

| | Debug | Release |
|---|---|---|
| Bundle ID | `com.shotshot.app.debug` | `com.shotshot.app` |
| URL scheme | `shotshot-debug://` | `shotshot://` |

The URL scheme comes from the `APP_URL_SCHEME` build setting, used in `Info.plist`.

## Consequences

### Positive
- Development never changes the installed app's settings or URL handling
- Debug-only settings (for example different hotkeys) are possible

### Negative
- The Debug app needs its own Screen Recording permission
- Both apps register the same default global hotkeys; quit one or change the shortcuts in the Debug app
