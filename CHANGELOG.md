# Changelog

All notable changes to Bambu Light are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow [Semantic Versioning](https://semver.org/).

## [Unreleased]

## [2.6.0] - 2026-12-27

### Added
- AMS filaments under the temperatures: each slot's colour, type and, for spools with a Bambu tag, how much is left, with the one in use outlined. Works with several AMS units and can be turned off in settings.

### Fixed
- Readings from one printer no longer linger after switching to another.

## [2.5.0] - 2026-12-27

### Added
- In a wide desktop window the controls move to the right of the printer or camera, and both grow with the window.
- Opening the app again while it is running shows its window.

### Fixed
- An empty "Bambu Light Settings" window could open by itself.

## [2.4.0] - 2026-12-27

### Added
- The desktop window can be resized by dragging its edges or corners. The printer or camera grows with it, and the size is remembered.
- Minimise the details in the desktop window to one line at the bottom with the light, progress, time left, temperatures and AMS humidity.

## [2.3.0] - 2026-12-27

### Added
- The model being printed also shows in 3D when signed in to Bambu Cloud, as long as the Mac is on the same network as the printer. It used to be an example shape.

### Fixed
- Printers with many files on their storage took too long to answer, so the model never loaded. The app now asks for the file by name first, waits longer, and tries again when the printer is busy.

## [2.2.0] - 2026-12-27

### Added
- Live camera as the main picture, in place of the 3D printer: choose it with the camera button or under Settings → General → Main picture. The choice is remembered.
- The camera also works when signed in to Bambu Cloud, as long as the Mac is on the same network as the printer.

### Changed
- The camera reconnects by itself when the stream drops or freezes, and shows when the picture isn't live. It only streams while the window can be seen.

## [2.1.0] - 2026-12-27

### Added
- Pause, continue or stop the print from the print card. Stopping asks for confirmation first.
- Desktop window: click the pin, or drag the menu bar window by its top edge, to keep the app on the desktop. It can be moved and closed, stays above other windows (optional), and comes back where you left it after a restart. While it is open, clicking the menu bar icon brings it forward instead of opening a second window.
- Right-click the menu bar icon to turn the light on or off.
- Change the print speed (Silent, Standard, Sport or Ludicrous) from the print card while a job is printing or paused. If the printer doesn't accept the change, the app says so and shows the real speed.

## [2.0.0] - 2026-12-26

A redesign of the whole app.

### Added
- The model being printed, in 3D: in LAN mode the app reads the sliced file from the printer's storage and grows a rough version of the real shape, layer by layer, with the nozzle following its walls. It can be turned off in settings. When the file can't be read, an example shape is shown and labelled as such.
- Print card with the file name, layer, time left and finish time.
- Optional print percentage in the menu bar.
- AMS humidity on the main page, from A (driest) to E (wettest). With several units it shows the wettest.
- Settings to choose which readings show: nozzle, bed, chamber and AMS humidity.
- What's New page after an update, and the version number in settings.
- First-run setup page that lists printers found on the network.
- Connection problems are explained on the main page, with a Retry or Settings button.

### Changed
- New 3D printer with a light that really lights the chamber, prints in the colour of the loaded filament, and turns when dragged. The A1 mini is drawn with its single arm.
- The light switch is now a full-width control, and temperatures have their own tiles.
- Settings are split into Printer, Light and General tabs.
- Liquid Glass controls on macOS 26 and later.
- The simple flat view and the app icon are redrawn.
- New, larger menu bar icon: a printer whose chamber fills in when the light is on.
- `build.sh` and `package.sh` take the version from this changelog by default.

### Fixed
- The P1S no longer shows a chamber temperature, because it has no chamber sensor.
- During first-time setup the form disappeared after the first character of the access code was typed.

## [1.1.0] - 2026-10-11

No changes to how the app behaves. This release adds project infrastructure and is the first build produced by GitHub Actions.

### Added
- MIT license.
- This changelog.
- Automated release builds: pushing a version tag builds the universal app on GitHub and publishes the zip.
- Continuous integration that runs the unit tests on every push.

## [1.0.0] - 2026-10-11

First release.

### Added
- Menu bar app with a one-click light switch, a global ⌃⌥L shortcut and an optional daily on/off schedule.
- Live nozzle, bed and chamber temperatures, print progress and time remaining, shown on a 3D or simple flat drawing of the printer.
- Notification when a print finishes or fails.
- LAN mode with printer discovery on the local network, and Bambu Cloud mode (Global and China regions, with verification and two-factor sign-in).
- Live camera view over LAN for P1S, P1P, A1 and A1 mini.
- Printer model detection from the serial number (P1S, P1P, X1 Carbon, X1, X1E, A1, A1 mini, H2D), with a manual override. The A1 series is drawn as an open frame.
- Status pill showing connected, offline and error states, VoiceOver labels, and a one-time launch-at-login prompt.
- Universal (Apple silicon and Intel) build, unit tests, and CI on GitHub Actions.

### Security
- LAN certificates are pinned on first connection (trust on first use), with a **Forget certificate** button.
- The access code and cloud token are stored in the macOS Keychain, and Keychain failures are reported.

### Reliability
- Automatic reconnection with backoff, reconnecting after sleep, and detection of dead connections.
- An expired cloud session sends you back to sign-in.
- The light switch confirms its state with the printer and corrects itself if the printer doesn't respond.

[Unreleased]: https://github.com/jimbobba2773/Bambu-Labs-Light-Switch/compare/v2.6.0...HEAD
[2.6.0]: https://github.com/jimbobba2773/Bambu-Labs-Light-Switch/compare/v2.5.0...v2.6.0
[2.5.0]: https://github.com/jimbobba2773/Bambu-Labs-Light-Switch/compare/v2.4.0...v2.5.0
[2.4.0]: https://github.com/jimbobba2773/Bambu-Labs-Light-Switch/compare/v2.3.0...v2.4.0
[2.3.0]: https://github.com/jimbobba2773/Bambu-Labs-Light-Switch/compare/v2.2.0...v2.3.0
[2.2.0]: https://github.com/jimbobba2773/Bambu-Labs-Light-Switch/compare/v2.1.0...v2.2.0
[2.1.0]: https://github.com/jimbobba2773/Bambu-Labs-Light-Switch/compare/v2.0.0...v2.1.0
[2.0.0]: https://github.com/jimbobba2773/Bambu-Labs-Light-Switch/compare/v1.1.0...v2.0.0
[1.1.0]: https://github.com/jimbobba2773/Bambu-Labs-Light-Switch/compare/v1.0.0...v1.1.0
[1.0.0]: https://github.com/jimbobba2773/Bambu-Labs-Light-Switch/releases/tag/v1.0.0
