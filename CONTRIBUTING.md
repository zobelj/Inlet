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
a self-signed code-signing certificate named `Inlet Local Signing`; see the README.

Note: the Command Line Tools don't include SwiftUI's macro plugins, so avoid `@State`,
`@Observable` and other SwiftUI macros, or the project won't build without full Xcode.

## Code layout

See the "How it works" table in the README. In short: `NotchController` owns the window and hover
logic, `NotchViewModel` is the state machine, `NotchViews` is all the SwiftUI, and each feature
(media, calendar, battery, HUD, camera) is its own service.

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
