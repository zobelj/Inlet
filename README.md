# Inlet

A free, open-source utility that turns the MacBook notch into a live activity area.

- **Hover to expand**: the notch grows with a spring animation to show the date, battery and media controls.
- **Now Playing**: track info, artwork, a progress bar and play/pause/skip for Apple Music and Spotify.
- **Live activity**: while music plays, the collapsed notch shows artwork and an animated equalizer.
- **Charging alerts**: plugging in or unplugging briefly shows the battery level.
- **Volume & brightness pop-up**: replaces the macOS pop-up with one in the notch (needs Accessibility). Option+Shift+key adjusts in finer steps; Option+key still opens Settings.
- **Upcoming events**: your next events today and tomorrow, with a **Join** button for Zoom, Meet, Teams, Webex and FaceTime links.
- **Camera mirror**: click the camera icon in the open panel to check your camera angle. The camera only runs while the mirror is showing.
- **Meeting alerts**: a card drops from the notch before a meeting (10 min by default) and when it starts. Click it to join the call.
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
Use the menu bar icon to open Settings or quit. Hold Option in that menu to preview a meeting alert.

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

Since macOS 15.4, third-party apps can't use the private MediaRemote framework,
so media info comes from scripting the players directly.

## Roadmap ideas

- Universal now-playing (browsers, etc.) via a MediaRemote adapter
- Drag-and-drop file shelf
- Bluetooth/AirPods connection alerts
- Global hotkey to open the camera mirror
- Settings window and multi-display support

## License

MIT
