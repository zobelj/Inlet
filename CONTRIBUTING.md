# Contributing to Inlet

Thanks for your interest! Bug reports, ideas and pull requests are all welcome.

## Building

You need macOS 14+ and either Xcode or just the Command Line Tools (`xcode-select --install`).

```sh
scripts/build-app.sh debug   # or release
open build/Inlet.app
```

macOS ties permissions (Accessibility, Camera, Automation) to the app's code signature, so with
the default ad-hoc signature you'll have to re-grant them after every build. To avoid that, create
a self-signed code-signing certificate; see below.

Note: the Command Line Tools don't include SwiftUI's macro plugins, so avoid `@State`,
`@Observable` and other SwiftUI macros, or the project won't build without full Xcode.

### Keep permissions between rebuilds

macOS ties permissions to the app's code signature. Ad-hoc signatures change on every build, so
you'd have to grant permissions again each time. To avoid that, create a self-signed certificate once:

1. Open **Keychain Access → Certificate Assistant → Create a Certificate…**
2. Name it `Inlet Local Signing`, set Identity Type to *Self Signed Root* and Certificate Type to *Code Signing*.
3. Rebuild. The script uses it automatically (or set `SIGN_IDENTITY` to use a different name).

Hold Option in the menu bar menu to preview a meeting alert.

## Code layout

`NotchController` owns the window and hover logic, `NotchViewModel` is the state machine,
`NotchViews` is all the SwiftUI, and each feature is its own service.

| File | Role |
|---|---|
| `InletApp.swift` | App delegate: one notch per display, optional menu bar item, reopen → Settings, wiring |
| `NotchController.swift` | Transparent, non-activating panel above the menu bar; hover hit-testing |
| `NotchViewModel.swift` | Mode state machine (idle / live / peek / expanded) and sizes |
| `NotchShape.swift` | Animatable notch outline |
| `NotchViews.swift` | SwiftUI views for every mode |
| `NowPlayingService.swift` | Now Playing state and controls; Music/Spotify scripting fallback |
| `MediaRemoteAdapter.swift` | Runs the bundled adapter (`Vendor/`) and parses its stream |
| `BatteryMonitor.swift` | IOKit power-source notifications |
| `SystemHUD.swift` | Media-key event tap, CoreAudio volume, DisplayServices brightness |
| `CalendarService.swift` | EventKit events, meeting-link detection, alert scheduling |
| `CameraMirror.swift` | AVFoundation capture session and mirrored preview |
| `LocalServersService.swift` / `ServerViews.swift` | Listening TCP ports via libproc (polled only while a notch is open), chips and the servers panel |
| `AppSettings.swift` / `SettingsView.swift` | Preferences and the settings window |
| `UpdaterService.swift` | Sparkle updater, with update reminders shown in the notch |
| `Onboarding.swift` / `PermissionsService.swift` | Welcome guide with an animated demo notch and live permission status |
| `StatusIcon.swift` | The menu bar glyph |

## App icon

The icon is drawn in code: `design/icon/render.swift`. To change it, edit that file and run
`scripts/make-icon.sh`, which writes `Resources/AppIcon.icns` (and a 1024 px preview at
`design/icon/icon-1024.png`); commit both.

## Releasing

1. Bump `VERSION` and add a matching `## x.y.z` section to `CHANGELOG.md`.
2. Commit, then tag and push: `git tag v0.2.0 && git push --tags`.

The **Release** workflow builds a universal app, signs it with the release certificate, zips it,
generates the Sparkle `appcast.xml` (EdDSA-signed, with the changelog as release notes), packages a
signed disk image for first installs (`scripts/make-dmg.sh`) and publishes all three to a GitHub
release. Updates always come from the zip; the disk image isn't in the appcast. The app's feed URL points at `releases/latest/download/appcast.xml`.

It needs three repository secrets: `RELEASE_CERT_P12` (base64 of the release certificate),
`RELEASE_CERT_PASSWORD`, and `SPARKLE_ED_PRIVATE_KEY` (from Sparkle's `generate_keys -x`).
All releases must be signed with the same certificate, or users' permissions reset on update.

## Guidelines

- **Event-driven, not polling.** Inlet runs all day, so idle cost matters. Use notifications and
  callbacks over timers; if something must be scheduled, schedule it for the exact moment it's needed.
- **Feel native.** Match macOS conventions and keep animations smooth.
- **Keep PRs focused.** One feature or fix per pull request, with a short description of what and why.
  For anything visual, a screenshot or screen recording helps a lot.
- **New permission or private API?** Mention it in the PR so it can be documented in the README.

## Reporting bugs

Open an issue using the bug report template, and include your macOS version and Mac model:
notch behaviour varies between machines.
