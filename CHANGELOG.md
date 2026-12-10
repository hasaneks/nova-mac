# Changelog

All notable changes to Nova are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [1.0.1] - 2026-12-10

First public release. Native macOS app for Apple Silicon, macOS 15 or later. Free and open source under the MIT License.

### Added

#### Notch panel

- A live panel that grows out of the camera notch on hover, one surface attached to the notch, with a compact activity view and an overview. Works on Macs without a notch as a slim top panel; independent per display.
- Modules:
  - **Music** — Apple Music, Spotify and YouTube / YouTube Music in the browser: artwork, progress, seeking and controls.
  - **AI agents** — live status of coding agent sessions (working, waiting for you, done) through a local hook, with usage limits.
  - **Prayer times** — any city worldwide, countdown to the next prayer and a reminder per prayer with its own lead time, in the location's time zone.
  - **Routines** — Pomodoro, 20-20-20 eye rest, breathing and water reminders, with quiet hours.
  - **To-dos** — quick entry, due times and reminders, kept on your Mac.
  - **Calendar** — what is left today and the next meeting.
  - **Clipboard history** — recent copies and screenshots; password-manager copies and API keys are skipped.
  - **Shelf** — drop files on the notch to keep them at hand; convert images and PDFs.
  - **Audio & devices** — per-app volume, output device, Bluetooth devices and a volume HUD in the notch.
  - **Health checks** — watch your own HTTP endpoints and get notified when one goes down and comes back.
  - **Smart home** — favorites and rooms from Home Assistant, Philips Hue, Shelly, Elgato, WLED, Nanoleaf and ESPHome over the local network, with automatic discovery, brightness, color temperature and color.
  - **Metrics** — RevenueCat, Adapty, GA4 live users and Railway deploys.
  - **System** — CPU, memory, battery and network.
  - **Clock**.

#### Desktop

- Desktop widgets placed per display, in 13 families (clock, note, system, health, prayer, weather, music, AI, Pomodoro, eye rest, breathing, water, home), each with several styles, in light, dark and matte.
- Native WidgetKit widgets for Notification Center and the desktop: clock, prayer, weather, system, to-dos, routines and home.
- Modes and scenes: separate layouts switched by hand, by time, by power source or with Shortcuts.
- Layout templates: export and import layouts without notes or private data.

#### Standby

- Full-screen clock, prayer and weather slideshow, started manually (⌃⌥⌘S) or after idle time.
- The standby clock as a macOS screen saver, installed from Standby settings.

#### Tools

- Storage cleanup: caches, old downloads, Xcode leftovers and large files, moved to the Trash only after you choose.
- App uninstaller: removes an app together with its leftovers in `~/Library` and `/Library`, all to the Trash.
- Launcher: ⌥Space opens apps and Nova actions from the notch.
- Nova lock: hide private content and curtain chosen apps behind Touch ID, your password or on-device face unlock.
- Keyboard sounds with quiet hours and per-app exclusions.
- Keep awake.

#### General

- Light, dark and matte appearances.
- English and Turkish, switchable in the app.
- Onboarding that suggests modules for how you work and asks only for the permissions those need.
- Weather from Open-Meteo; the app depends on no paid or metered service.
- Secrets stored in the Keychain; no account, analytics or tracking.

[Unreleased]: https://github.com/hasaneks/nova-mac/compare/v1.0.1...HEAD
[1.0.1]: https://github.com/hasaneks/nova-mac/releases/tag/v1.0.1
