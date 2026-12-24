<p align="center">
  <img src="design/icon/icon-1024.png" width="160" alt="Inlet app icon">
</p>

<h1 align="center">Inlet</h1>

<p align="center">
  <strong>Your MacBook's notch, put to work.</strong><br>
  Music, meetings, volume and more, right where your eyes already are.<br>
  Free and open source.
</p>

<p align="center">
  <a href="https://github.com/zobelj/Inlet/releases/latest"><strong>Download the beta</strong></a>
  ·
  <a href="#install">Install guide</a>
  ·
  <a href="#build-from-source">Build from source</a>
</p>

<!-- TODO: demo GIF of the notch expanding with music playing -->

## Features

**Hover the notch** and it springs open into a small panel with your music, your next events, the
date and your battery. Move away and it tucks back in.

- 🎵 **Now Playing from any app.** Spotify, Apple Music, podcasts, even a YouTube tab in your
  browser. Artwork, a click-to-seek progress bar and playback controls (±15 s for web video).
  While something plays, the closed notch shows the artwork and a little equalizer.
- 🔊 **Volume and brightness, in the notch.** Replaces the big macOS pop-up with a slim one beside
  the notch. Hold ⌥⇧ while pressing the keys for finer steps.
- 📅 **Upcoming events** for today and tomorrow, with a **Join** button for Zoom, Google Meet,
  Teams, Webex, FaceTime and Whereby links.
- ⏰ **Meeting alerts.** A card drops from the notch 10 minutes before a meeting and again when it
  starts. Click it to join the call.
- 🪞 **Camera mirror.** Check your hair and camera angle before a call, one click from the notch.
  The camera only runs while the mirror is open.
- 🔋 **Charging alerts** when you plug in or unplug.
- 🧑‍💻 **Local servers** (optional, for developers). See which dev servers are listening on which
  ports, right on the home panel. Open one in the browser, copy its URL or stop it, or expand the
  notch into the full list. Inlet only checks while the notch is open.
- 🖥️ **External displays.** Optionally show a notch on displays that don't have one.
- 🔄 **Automatic updates**, announced by a small card in the notch rather than a window.

Everything can be switched off individually in Settings.

## Why Inlet?

Notch utilities like Alcove are lovely, but they're paid and closed. Inlet
aims to be just as polished, and it's free, open source, needs no account and collects nothing.

It's also built to be light. Inlet runs all day, so it does nothing while nothing's happening:
music, calendar, battery, volume and display changes all arrive as system events, with no
polling timers. Even the equalizer animates in Core Animation, off the main thread.

## Install

Inlet needs **macOS 14 Sonoma or later**. It works best on a MacBook with a notch, but can show a
virtual notch on any display.

1. Download `Inlet-x.y.z.dmg` from the [latest release](https://github.com/zobelj/Inlet/releases/latest),
   open it and drag **Inlet** onto the Applications folder.
2. Open it. Because the beta isn't notarized by Apple yet, macOS will refuse the first time.
   Open **System Settings → Privacy & Security**, scroll down and click **Open Anyway**.
   You only need to do this once; updates install normally after that.
3. A short welcome guide walks you through the features and permissions.

Inlet lives in the menu bar (look for the little island), not the Dock. Use it to open Settings,
reopen the welcome guide, check for updates or quit. Opening Inlet again while it's running (from
Applications or Spotlight) also brings up Settings, so you can turn off **Show in menu bar** there
and still find your way back.

### Permissions

All optional. Each one only unlocks the feature next to it.

| Permission | Used for |
|---|---|
| Accessibility | Replacing the macOS volume and brightness pop-up |
| Calendars | Upcoming events and meeting alerts |
| Camera | The camera mirror, only while it's open |

If Inlet ever falls back to controlling Spotify and Apple Music directly (see
[How Now Playing works](#how-now-playing-works)), macOS also asks permission for those.

## Privacy

Inlet has no analytics, no accounts and no servers. Calendar data, camera frames and what you're
listening to never leave your Mac. The only network requests are Sparkle's update check against
this repository's releases and, in one fallback case, album artwork from Spotify.

## Build from source

No Xcode needed; the Command Line Tools are enough (`xcode-select --install`).

```sh
git clone https://github.com/zobelj/Inlet.git
cd Inlet
scripts/build-app.sh          # builds build/Inlet.app
open build/Inlet.app
```

To keep macOS permissions between rebuilds, see [CONTRIBUTING.md](CONTRIBUTING.md#keep-permissions-between-rebuilds).

## How Now Playing works

Since macOS 15.4, apps can no longer read the system's Now Playing information directly. Apple's
own `/usr/bin/perl` still can, so Inlet bundles
[mediaremote-adapter](https://github.com/ungive/mediaremote-adapter), which perl loads and which
streams changes as they happen: one long-lived process, no polling. A tiny watchdog makes sure it
stops whenever Inlet does, even after a crash. If a future macOS closes this route, Inlet notices
and falls back to talking to Spotify and Apple Music directly.

## Roadmap

- Drag-and-drop file shelf
- Bluetooth and AirPods connection alerts
- A global shortcut for the camera mirror

Ideas and bug reports are welcome in [Issues](https://github.com/zobelj/Inlet/issues). See
[CONTRIBUTING.md](CONTRIBUTING.md) if you'd like to help.

## Acknowledgements

- [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter) by Jonas van den Berg,
  BSD-3-Clause (its license ships inside the app)
- [Sparkle](https://sparkle-project.org) for updates, MIT

## License

[MIT](LICENSE)
