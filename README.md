<p align="center">
  <img src="Resources/Assets.xcassets/AppIcon.appiconset/icon_256x256.png" width="112" alt="Nova icon">
</p>

<h1 align="center">Nova</h1>

<p align="center">
  <b>Your MacBook's notch, finally useful.</b><br>
  A live notch panel, desktop widgets and a calm standby screen in one native macOS app. Free and open source.
</p>

<p align="center">
  <b>English</b> · <a href="README.tr.md">Türkçe</a>
</p>

<p align="center">
  <a href="https://github.com/hasaneks/nova-mac/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/hasaneks/nova-mac?label=release&color=black"></a>
  <img alt="macOS 15+" src="https://img.shields.io/badge/macOS-15%2B-black">
  <img alt="Apple Silicon" src="https://img.shields.io/badge/Apple%20Silicon-arm64-black">
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-orange">
  <a href="LICENSE"><img alt="MIT" src="https://img.shields.io/badge/license-MIT-blue"></a>
</p>

<p align="center">
  <a href="https://github.com/hasaneks/nova-mac/releases/latest"><b>⬇ Download Nova 1.0.1</b></a>
  &nbsp;·&nbsp; signed and notarized &nbsp;·&nbsp; macOS 15+ · Apple Silicon
</p>

<p align="center">
  <a href="https://youtu.be/q68a6u_GPIk"><img src="https://img.youtube.com/vi/q68a6u_GPIk/maxresdefault.jpg" width="820" alt="Nova · Notch film"></a><br>
  <sub>▶ Films: <a href="https://youtu.be/q68a6u_GPIk">Notch</a> · <a href="https://youtu.be/qTmkrcQTBWI">Music</a> · <a href="https://youtu.be/aLUgp6v3Vjw">Smart Home</a></sub>
</p>

---

## Contents

- [What is Nova?](#what-is-nova)
- [Notch panel](#notch-panel)
  - [Notch modules](#notch-modules)
- [Desktop widgets](#desktop-widgets)
- [Native macOS widgets](#native-macos-widgets)
- [Modes, scenes and automation](#modes-scenes-and-automation)
- [Standby and screen saver](#standby-and-screen-saver)
- [Tools](#tools)
- [Install](#install)
- [Privacy and permissions](#privacy-and-permissions)
- [FAQ](#faq)
- [Roadmap](#roadmap) · [Contributing](#contributing) · [Development](#development) · [License](#license)

## What is Nova?

Nova adds three surfaces to your Mac. Each one works on every display independently, and you turn on only what you want.

| | Surface | What it is |
| --- | --- | --- |
| <img src="docs/media/en/notch-overview.jpg" width="260" alt="Notch panel"> | **Notch panel** | Lives around the camera notch. Shows live activity beside the camera, short alerts below it, and a full panel of modules when you hover. |
| <img src="docs/media/en/widgets-dark.jpg" width="260" alt="Desktop widgets"> | **Desktop widgets** | 13 widget families with several styles each, placed per display, in light, dark or matte. Native macOS widgets are included. |
| <img src="docs/media/en/standby.jpg" width="260" alt="Standby"> | **Standby** | A full-screen clock, prayer, weather and calendar view for when you step away. Also available as a macOS screen saver. |

Every feature is free. No account, no analytics, no tracking.

---

## Notch panel

The notch panel is the heart of Nova. It is **one surface attached to the physical notch**: the compact state, the alerts and the open panel all grow out of the camera housing as a single shape, with no gap and no floating cards. Nothing is ever drawn in the camera area itself.

<p align="center">
  <img src="docs/media/en/notch-compact.jpg" width="49%" alt="Compact notch with music playing">
  <img src="docs/media/en/notch-overview.jpg" width="49%" alt="Open notch panel overview">
</p>

### Compact state

When the panel is closed, the "wings" beside the camera show what is going on right now. One activity owns the wings at a time:

| Priority | Shows in the wings |
| --- | --- |
| 1 | A running routine: pomodoro, focus timer, breathing; eye rest and water near their end or in a short pulse |
| 2 | Music that is playing: artwork and a live level meter |
| 3 | A browser download in progress (opt-in) |
| 4 | An alert: a service that is down, or an AI agent waiting for you |
| 5 | Keep awake, when nothing else is active |

With nothing to show, the notch stays plain black.

### Peek alerts

Short events slide out below the notch for a few seconds and then fold back. They queue by priority, so direct feedback comes first and nothing overlaps.

| Alert | What you see |
| --- | --- |
| **Charging** | Charger connected, battery level filling up |
| **Charger full** | Fully charged |
| **Devices** | Bluetooth headphones and speakers connecting or disconnecting, with a battery ring |
| **Volume HUD** | Replaces the system volume overlay with a level bar in the notch; display dimming shows the same way |
| **Music** | Track changes |
| **Routines** | Pomodoro phases, eye rest, breathing and water reminders |
| **AI agents** | "Approval needed" and "done" notices for coding agents (all, approvals only, or off) |
| **Services** | An endpoint going down and coming back |
| **Prayer** | Reminders before a prayer and when its time begins |
| **Makers** | New sale and deploy finished or failed (Metrics module, opt-in) |
| **Clipboard** | Screenshot added |

<p align="center">
  <img src="docs/media/en/notch-ai-approval.jpg" width="820" alt="AI approval notice in the notch">
</p>

### Open panel

- **Hover to peek, click to open.** Resting on the notch shows a one-row peek with the live activity's controls; you can switch it to open the full panel after a moment instead.
- **Click** opens the panel, pins it, or plays/pauses music, your choice. An unpinned panel closes on its own after a delay you set.
- **Overview** puts a one-line card for every module on one page; each card opens its module.
- **Swipe or scroll** to switch modules (or tracks), with optional haptic feedback and a reverse direction.
- **Remember page:** the last module comes back when you reopen within a set time.
- **Hide details** hides track names, project names and other private text, for presentations and screen sharing.
- **Hide in full-screen focus:** the notch steps aside for full-screen writing, presentations and video, and still opens when the pointer reaches the camera.

### Tab bar layouts

| Layout | Where the module icons sit |
| --- | --- |
| **Top** | In the header row beside the camera |
| **Dock** | A capsule along the bottom edge inside the panel |
| **Floating** | The same capsule just below the panel, detached |

### Size and displays

- **Adjustable size:** closed band width and height (Small, Medium, Large presets or custom), open panel width and maximum height.
- **Per display:** set one size for all displays or a separate size for each.
- **Macs without a notch** get a slim panel attached to the top edge of the built-in display, on by default.
- **External displays** can get the same top panel; it is off until you turn it on per display.

<p align="center">
  <img src="docs/media/en/notch-music.jpg" width="49%" alt="Music in the notch">
  <img src="docs/media/en/notch-ai.jpg" width="49%" alt="AI agents in the notch">
</p>

### Notch modules

Pick the modules you want, drag them into order, and configure each one from its own settings. Music, AI agents, Services, Prayer, Timers, Sound, Shelf and System are on by default; To-do, Calendar, Clipboard, Home, Metrics and Clock are opt-in.

#### Music

- Apple Music, Spotify, and YouTube or YouTube Music playing in Safari, Chrome, Brave, Edge or Arc.
- Artwork, title, progress, play/pause, previous and next.
- Automatic source, or a fixed player.
- Browser playback needs "Allow JavaScript from Apple Events" in the browser; Nova shows the steps.

#### AI agents

- Live sessions of **Claude Code, Codex, Cursor and Antigravity**: working, waiting for your approval or answer, response ended, failed.
- **Install & connect** adds Nova's observer to the tool's hook settings; existing settings are kept and backed up. A manual setup guide is included.
- **Usage:** Claude Code context and 5-hour / 7-day limits (through its status line) and Codex plan limits, when the tool reports them.
- **History:** 30 days of activity with streaks, turns, steps and tokens.
- **Local servers:** lists dev servers listening on your Mac, with a quick open.
- Nova only shows status. It never approves, blocks or sends commands to an agent.
- Only a short session title is kept (the first line of your first prompt, up to 60 characters); full prompts, commands, tool output and transcripts are never recorded. See [docs/AI_INTEGRATION.md](docs/AI_INTEGRATION.md).

#### Prayer times

<img src="docs/media/en/notch-prayer.jpg" width="420" align="right" alt="Prayer times in the notch">

- Times for any city worldwide, or your current location; the city's own time zone sets the day.
- Countdown to the next prayer.
- A reminder per prayer with its own minutes-before value, plus an optional reminder at prayer time.
- Delivery per prayer: notification, notch and sound, each on or off.
- **Prayer log:** mark prayed, missed or made up; weekly view and day streak; an optional "Prayed yet?" follow-up before the time ends.

<br clear="right">

#### Routines

- **Pomodoro** with work, short break and long break.
- **Focus timer** with a duration ruler or a stopwatch.
- **20-20-20 eye rest**, **breathing** and **water** reminders.
- Alert style per routine: card, full-screen session or silent.
- Quiet hours, snooze and skip, and "wait while typing".
- Notification, notch and sound channels per routine.

<p align="center"><img src="docs/media/en/notch-routines.jpg" width="820" alt="Routines in the notch"></p>

#### To-dos

- Quick entry that understands times ("New task · tomorrow 3 pm").
- Reminders with presets (in 15 minutes, in 1 hour, this evening) and a default reminder time.
- Overdue badge, reorder, hide or auto-clear completed tasks.

<p align="center"><img src="docs/media/en/notch-todo.jpg" width="820" alt="To-dos in the notch"></p>

#### Calendar

- What is left today, the meeting happening now and the next one.
- "Meeting in 5 min" heads-up and a **Join** button for meeting links.
- Uses the calendars on your Mac, including Google accounts added in Internet Accounts.

#### Clipboard history

- Text, links, images and files, with search and a shortcut.
- Pin items; only pinned items persist if you want.
- Keep history for 24 hours, 7 days, 30 days or without limit.
- Screenshots can be added automatically, with Quick Look and Show in Finder.
- Skips copies that apps mark as concealed or transient (password managers), secret keys, and apps you exclude.

#### Shelf

<img src="docs/media/en/notch-shelf-drop.jpg" width="420" align="right" alt="Dropping files on the shelf">

- Drag files onto the notch to keep them at hand; drag them out again anywhere.
- Share, AirDrop all, Show in Finder.
- **Convert:**
  - Images: to HEIC, JPEG, PNG or WebP with a quality setting, resize, remove background.
  - PDFs: merge, compress.
  - Video: to MP4 or MOV, compress to 1080p or 720p, trim, make a GIF.
  - Zip files, or extract archives.

<br clear="right">

#### Audio and devices

- Output device and volume.
- **Per-app volume** with mute and a three-band equalizer.
- Paired **Bluetooth** devices with battery, connect and disconnect.
- Software dimming per display.

#### Health checks

<img src="docs/media/en/notch-health.jpg" width="420" align="right" alt="Service health in the notch">

- Watch your own HTTP/HTTPS endpoints: method, expected status range, interval and timeout.
- Custom headers; secret values are stored in the Keychain.
- Nova tells you once when a service goes down and once when it is back.
- While the Mac sleeps or is offline, a service shows as paused, not down.

<br clear="right">

#### Smart home

Control your home from the notch. Nova talks to your devices directly on the local network.

| Works with | |
| --- | --- |
| **Home Assistant** | Entities you mark as favorites, grouped by room: lights, switches, plugs, climate, covers, fans, locks, media players, scenes and scripts. Remote access through your Home Assistant https address is supported. |
| **Philips Hue** | Lights and rooms; pair with the bridge's button |
| **Shelly · Elgato · WLED · Nanoleaf · ESPHome** | Plugs and relays, Key Lights, LED strips, panels and DIY devices |

- **Find devices automatically** on your network, or add one by IP address.
- **Tap to toggle**; open a tile for brightness, color temperature, color, position or speed.
- **Favorites and rooms** decide what the notch shows; native **Home widgets** bring them to the desktop and Notification Center.
- Tokens and passwords stay in the Keychain.

<p align="center">
  <img src="docs/media/en/notch-home.jpg" width="49%" alt="Smart home tiles in the notch">
  <img src="docs/media/en/notch-home-detail-color.jpg" width="49%" alt="Brightness and color for a light">
</p>

#### Metrics

For people who ship apps and services. Opt-in, keys in the Keychain.

| Provider | Shows |
| --- | --- |
| **RevenueCat · Adapty** | Revenue (gross, proceeds or net), MRR, subscriptions and trials for today, 7 or 28 days; new-sale alerts |
| **Google Analytics 4** | Active users in the last 30 minutes, top pages and countries |
| **Railway** | Deploy status per project; finished and failed deploy alerts |

#### System

- CPU, GPU, memory with pressure and swap, disk, network up/down.
- Battery level, health, capacity and time to full or empty; thermal state.
- Quit or force quit apps that use the most memory.

---

## Desktop widgets

<p align="center"><img src="docs/media/en/widgets-light.jpg" width="820" alt="Desktop widgets, light"></p>

**13 widget families**, each with its own styles:

| Family | Styles |
| --- | --- |
| Clock | Digital, Swiss, Minimal, Flip, Words, World |
| Note | Paper, Sticky, List (Nova notes, or Apple Notes read-only) |
| System | Rings, Graph, Battery |
| Health checks | List, Grid |
| Prayer | Silhouette, Ring, List, Minimal |
| Weather | Scene, Card, Minimal, Weekly |
| Music | Artwork, Vinyl, Compact |
| AI | Sessions |
| Pomodoro | Tomato, Ring |
| Eye rest | Blink, Ring |
| Breathing | Bloom, Ring |
| Water | Wave, Ring |
| Home | Tiles, List, Rooms |

- **Studio** editor: a live canvas per display with a widget gallery, layers, alignment guides and undo.
- **Three looks:** light glass, dark glass and matte; per scene, with accent color, background, corners and text size.
- **Per display:** every display keeps its own layout. Layouts are saved when a display is unplugged and come back when it returns; you can copy a layout to another display.
- Clock options: 12/24 h, seconds, typeface, weight, time zone and world cities.
- Weather from Open-Meteo (free, no key), with optional animated conditions. Builds signed with your own WeatherKit-enabled profile use WeatherKit.
- Off by default; turn on in Settings › Widgets.

<p align="center">
  <img src="docs/media/en/widgets-dark.jpg" width="49%" alt="Desktop widgets, dark">
  <img src="docs/media/en/widgets-matte.jpg" width="49%" alt="Desktop widgets, matte">
</p>

## Native macOS widgets

WidgetKit widgets for the desktop and Notification Center:

| Widget | Sizes | Interactive |
| --- | --- | --- |
| Clock | S · M · L | |
| Prayer | S · M · L | |
| Weather | S · M | |
| System | S · M | |
| To-do | S · M · L | Check off tasks |
| Routines | S · M | Start and pause |
| Home | S · M · L | Toggle favorites |
| Home device | S | Toggle one device |
| Home room | M · L | Toggle a room's devices |
| Home scenes | S · M | Run scenes |

## Modes, scenes and automation

- **Modes** save your whole setup: layouts on every display and their scenes. Create as many as you need (Work, Focus, Evening…).
- **Scenes** are looks inside a mode; a **scene cycle** can rotate them on an interval.
- **Automation rules** switch modes:
  - **Schedule:** days of the week, start and end time, time zone.
  - **Power:** on the power adapter or on battery.
  - A manual pick overrides rules for a while.
- **Shortcuts:** "Select Nova mode" and "Open Standby" actions.
- **Templates:** export a layout as a file and import it as a new mode. Templates carry layout and appearance, not your notes or other data.

## Standby and screen saver

<p align="center">
  <img src="docs/media/en/standby-night.jpg" width="49%" alt="Standby at night">
  <img src="docs/media/en/standby-weather.jpg" width="49%" alt="Standby weather">
</p>

- **Pages:** Clock, Clock + Prayer, Prayer scene, Weather, Calendar, Smart Stack, Photo and Scene. Reorder them and rotate on a timer.
- **Clock faces:** Digital, Flip, Swiss, Words.
- **Opens** manually (⌃⌥⌘S or Shortcuts), when idle, or only when idle on power.
- **Night mode** with its own start and end time.
- Main display or all displays; can keep the display on while charging.
- **Screen saver:** install the standby clock as a real macOS screen saver.
- Standby is a Nova window, not the macOS lock screen. It does not secure your Mac.

## Tools

| | |
| --- | --- |
| 🧹 **Storage cleanup** | Scans app and developer caches, Xcode DerivedData and archives, iPhone backups, old downloads, large files and the Trash. You choose what goes to the Trash. |
| 🗑 **App uninstaller** | Removes an app *and* the files it leaves in `~/Library` and `/Library`: support files, caches, preferences, containers, logs, launch agents and helpers. Everything goes to the Trash, so it can be undone. |
| ⌨️ **Launcher** | ⌥Space (or ⇧⌘Space) opens a search from the notch: apps, files, a calculator, unit conversion ("5 km to mi") and Nova actions such as modes, routines, keep awake and standby. |
| 🔒 **Nova Lock** | Protects private content and Settings behind Touch ID, your password or face unlock, and curtains apps you choose. Relocks after idle time or on sleep. |
| 🙂 **Face unlock** | Optional. Downloads a model once; face data stays in this Mac's Keychain. It is not Face ID, and Touch ID and your password always work. |
| 🎹 **Keyboard sounds** | Clicky, Thock, Tactile and Typewriter packs, with room echo, mute during calls and silence in apps you pick. |
| ☕ **Keep awake** | Keeps the Mac awake for a set time, until a time, or indefinitely. |
| ▤ **Menu bar divider** | Hides menu bar icons behind a divider you can toggle. |

<p align="center">
  <img src="docs/media/en/settings-apps.jpg" width="49%" alt="App uninstaller">
  <img src="docs/media/en/settings-storage.jpg" width="49%" alt="Storage cleanup">
</p>

---

## Install

### Download

**[Download Nova 1.0.1](https://github.com/hasaneks/nova-mac/releases/latest)**, open the DMG and drag Nova to Applications. The app is signed and notarized.

### Build from source

```bash
git clone https://github.com/hasaneks/nova-mac.git && cd nova-mac && make install
```

This builds the Release app and installs it as `/Applications/Nova.app`. See [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) for signing with your own Apple team.

### Requirements

| | |
| --- | --- |
| Run | macOS 15 or later, Apple Silicon (M1 or newer) |
| Build | Xcode 26, Swift 6, Python 3 |
| Languages | English, Turkish |

### First run

1. **Welcome:** pick what you will use Nova for (coding, design, study, meetings, prayer times, healthy breaks). Nova suggests notch modules and routines and asks only for the permissions those need.
2. **Settings** (menu bar icon › gear): turn on what you want.
   - *Notch*: modules, behavior, size and displays.
   - *Widgets*: desktop widgets (off by default).
   - *Standby*: the standby screen and its ⌃⌥⌘S shortcut (off by default).
3. **Hover the notch** to open it; swipe to switch modules.

## Privacy and permissions

- Everything runs on your Mac. No account, no analytics, no tracking.
- API keys, tokens and passwords are kept in the macOS Keychain.
- Network access is only for features you turn on: prayer times, weather, metrics, your health checks and smart home devices.
- Each permission is asked only when you turn on a feature that needs it:

| Permission | Used for |
| --- | --- |
| Automation | Music players and browsers, Apple Notes |
| Accessibility | Volume keys and the notch volume HUD; keyboard sounds |
| Input Monitoring | Keyboard sounds (alternative to Accessibility) |
| Audio recording | Per-app volume |
| Bluetooth | Listing and connecting paired devices |
| Calendars | Calendar module |
| Location | Prayer times for where you are (or type a city) |
| Notifications | Routine, prayer, to-do and service alerts |
| Local network | Smart home devices |
| Camera | Face unlock, only while it scans; images never leave the Mac and are not stored |
| Desktop, Documents, Downloads | Saving converted shelf files, storage scan, download progress |
| Full Disk Access (optional) | Finding every leftover file in the uninstaller and storage scan |

## FAQ

**Is Nova really free?**
Yes. Every feature is free and the code is MIT licensed.

**My Mac has no notch. Does it work?**
Yes. Nova shows a slim panel attached to the top of the screen instead, on the built-in display by default and on external displays if you turn it on.

**Does it run on Intel Macs?**
No. Nova needs Apple Silicon and macOS 15 or later.

**Can Nova approve AI agent requests for me?**
No. It shows status and tells you when an agent is waiting. The decision stays with you.

**Is Standby a lock screen?**
No. It is a Nova window. Use the macOS lock screen to secure your Mac.

**Which languages are supported?**
English and Turkish. Translations are welcome, see [Contributing](#contributing).

## Roadmap

What is planned next: [ROADMAP.md](ROADMAP.md) · [Türkçe](ROADMAP.tr.md). Release notes are in [CHANGELOG.md](CHANGELOG.md).

## Contributing

Anyone can contribute. Bug reports, feature ideas, pull requests and translations are all welcome. Start with [CONTRIBUTING.md](CONTRIBUTING.md), and please follow the [Code of Conduct](CODE_OF_CONDUCT.md). Security issues: see [SECURITY.md](SECURITY.md).

## Development

[docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) covers build commands, project layout, signing with your own Apple team (`NOVA_TEAM_ID` / `NOVA_BUNDLE_ID`), the offscreen gallery and permission notes. Product scope: [docs/PRODUCT.md](docs/PRODUCT.md). Design language: [docs/design/README.md](docs/design/README.md). `make test` must pass before a pull request.

## License

[MIT](LICENSE) © Hasan Ekşi. Every feature is free.
