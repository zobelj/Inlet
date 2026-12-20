# Inlet

A free, open-source utility that turns the MacBook notch into a live activity area.

- **Hover to expand**: the notch grows with a spring animation to show the date, battery and media controls.
- **Now Playing from any app**: music, podcasts, and video in browser tabs, with artwork (or the app's icon), a click-to-seek progress bar, and play/pause/skip (±15 s for web video).
- **Live activity**: while music plays, the collapsed notch shows artwork and an animated equalizer.
- **Charging alerts**: plugging in or unplugging briefly shows the battery level.
- **Volume & brightness pop-up**: replaces the macOS pop-up with one in the notch (needs Accessibility). Option+Shift+key adjusts in finer steps; Option+key still opens Settings.
- **Upcoming events**: your next events today and tomorrow, with a **Join** button for Zoom, Meet, Teams, Webex and FaceTime links.
- **Camera mirror**: click the camera icon in the open panel to check your camera angle. The camera only runs while the mirror is showing.
- **Meeting alerts**: a card drops from the notch before a meeting (10 min by default) and when it starts. Click it to join the call.
- **Automatic updates** via [Sparkle](https://sparkle-project.org): new versions show up as a gentle card in the notch, not a window in your face.
- **Settings** (menu bar icon → Settings…, or ⌘,): switch features on and off, choose calendars, set alert timing, and optionally show a notch on external or notch-less displays.

Requires macOS 14+.

## Build

Full Xcode isn't required; the Command Line Tools are enough.

```sh
scripts/build-app.sh          # builds build/Inlet.app
open build/Inlet.app
```

The first time a player is running, macOS asks for permission to control Music or Spotify.

### Keep permissions between rebuilds

macOS links permissions to the app's code signature. Ad-hoc signatures change on every build, so
you'd have to grant permissions again each time. To avoid that, create a self-signed certificate once:

1. Open **Keychain Access → Certificate Assistant → Create a Certificate…**
2. Name it `Inlet Local Signing`, set Identity Type to *Self Signed Root* and Certificate Type to *Code Signing*.
3. Rebuild. The script uses it automatically (or set `SIGN_IDENTITY` to use a different name).
A welcome guide walks through permissions on first launch (reopen it from the menu bar icon). Use the menu bar icon to open Settings or quit. Hold Option in that menu to preview a meeting alert.

## Releasing

1. Bump `VERSION` and add a matching `## x.y.z` section to `CHANGELOG.md`.
2. Commit, then tag and push: `git tag v0.2.0 && git push --tags`.

The **Release** workflow builds a universal app, signs it with the release certificate, zips it,
generates the Sparkle `appcast.xml` (EdDSA-signed, with the changelog as release notes) and publishes
both to a GitHub release. The app's feed URL points at `releases/latest/download/appcast.xml`.

It needs three repository secrets: `RELEASE_CERT_P12` (base64 of the release certificate),
`RELEASE_CERT_PASSWORD`, and `SPARKLE_ED_PRIVATE_KEY` (from Sparkle's `generate_keys -x`).
All releases must be signed with the same certificate, or users' permissions reset on update.

## How it works

| File | Role |
|---|---|
| `NotchController.swift` | Transparent, non-activating panel above the menu bar; hover hit-testing |
| `NotchViewModel.swift` | Mode state machine (idle / live / peek / expanded) and sizes |
| `NotchShape.swift` | Animatable notch outline |
| `NotchViews.swift` | SwiftUI views for every mode |
| `NowPlayingService.swift` | AppleScript bridge to Music and Spotify |
| `BatteryMonitor.swift` | IOKit power-source notifications |
| `SystemHUD.swift` | Media-key event tap, CoreAudio volume, DisplayServices brightness |
| `CalendarService.swift` | EventKit events and meeting-link detection |
| `CameraMirror.swift` | AVFoundation capture session and mirrored preview |
| `AppSettings.swift` / `SettingsView.swift` | Preferences and the settings window |
| `MediaRemoteAdapter.swift` | Runs the bundled adapter and parses its stream |
| `UpdaterService.swift` | Sparkle updater, with update reminders shown in the notch |
| `Onboarding.swift` / `PermissionsService.swift` | Welcome guide with an animated demo notch and live permission status |

Since macOS 15.4, third-party apps can't read the private MediaRemote framework that powers
system-wide Now Playing. Apple's own `/usr/bin/perl` still can, so Inlet bundles
[mediaremote-adapter](https://github.com/ungive/mediaremote-adapter) (in `Vendor/`), which perl
loads and which streams changes as JSON: one long-lived process, no polling. A small watchdog stops
it whenever Inlet exits, even on a crash. If a future macOS closes this route, the adapter's
self-test fails and Inlet falls back to scripting Music and Spotify directly.

## Roadmap ideas

- Universal now-playing (browsers, etc.) via a MediaRemote adapter
- Drag-and-drop file shelf
- Bluetooth/AirPods connection alerts
- Global hotkey to open the camera mirror
- Settings window and multi-display support

## App icon

The icon is drawn in code: `design/icon/render.swift`. To change it, edit that file and run
`scripts/make-icon.sh`, which writes `Resources/AppIcon.icns` (and a 1024 px preview at
`design/icon/icon-1024.png`); commit both.

## Acknowledgements

- [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter) by Jonas van den Berg, BSD-3-Clause
  (bundled in the app as `mediaremote-adapter-LICENSE.txt`)
- [Sparkle](https://sparkle-project.org), MIT

## License

MIT
