# Nova product overview

Nova is a native macOS app that turns the MacBook notch into a live, glanceable panel, and adds desktop widgets and a standby screen around it. It is free and open source (MIT), built in Swift 6 with SwiftUI and AppKit, for Apple Silicon Macs on macOS 15 and later.

Visual rules live in the [design language](design/README.md). Planned work is in the [roadmap](../ROADMAP.md).

## Surfaces

Every surface is off until the user turns it on, and each display can be configured on its own.

| Surface | What it is |
| --- | --- |
| **Notch panel** (headline) | A panel that grows out of the physical notch: an idle compact envelope, short peek alerts, a hover panel and expanded modules. On displays without a notch it is a slim panel attached to the top edge. |
| **Desktop widgets** | 13 widget families with several styles each, laid out per display. Layouts are saved as **modes** (Work, Focus, Evening…), each holding one or more **scenes**. |
| **Native widgets** | WidgetKit widgets for Notification Center and the desktop: clock, prayer, weather, system, to-dos, routines and home. |
| **Standby** | A full-screen clock, prayer and weather view for when you step away, started manually (⌃⌥⌘S) or after idle time. Also available as a macOS screen saver. |
| **Menu bar** | Quick status, mode switching and Settings. |

### Notch modules

Music · AI agents · Prayer times · Routines (Pomodoro, eye rest, breathing, water) · To-dos · Calendar · Clipboard history · Shelf (files, image/PDF conversion, archive extraction) · Audio & devices (per-app volume, output, Bluetooth, volume HUD) · Health checks · Smart home · Metrics · System.

Peek alerts cover charging, device connections, volume, agents waiting for approval or finishing, routines, prayer reminders and endpoint outages and recoveries.

### Tools

Storage cleanup · App uninstaller (moves an app and its leftovers to the Trash) · Launcher (⌥Space) · Nova lock (hides private content and curtains chosen apps behind Touch ID, password or on-device face unlock) · Keyboard sounds · Layout templates (export/import without personal data).

## Principles

- **The notch is one surface.** Alerts and the panel are a continuous extension of the physical notch: no floating cards, no gap, nothing in the camera area.
- **Few words.** Short labels, icons and direct previews instead of help text. Accessibility labels are always kept.
- **Quiet by default.** Hidden surfaces and turned-off features run no timers, network requests or animation.
- **Honest states.** Missing permission, data or provider access is shown as missing, never filled with sample data.
- **Official APIs only.** No private frameworks, no undocumented system logs.
- **Nova observes, it doesn't act for you.** It shows an agent waiting for approval; it never approves.

## Data and privacy

- Everything runs on the Mac. No account, analytics or tracking.
- API keys, tokens and passwords are stored in the macOS Keychain. Logs never contain tokens, note text or sensitive endpoint parameters.
- Permissions are requested only when a feature that needs them is turned on (Automation, Accessibility, Calendars, Location, Notifications, Local Network, Camera, optional Full Disk Access).
- Each surface can **hide details** (titles, project names, notes) for screen sharing or presentations.
- Clipboard history skips items marked concealed or transient (password managers).
- Face unlock runs on device; camera frames never leave the Mac.
- Standby is a Nova window. It is never presented as the macOS lock screen.

## Integrations and technical boundaries

| Area | How it works | Boundary |
| --- | --- | --- |
| **Weather** | Open-Meteo (no key, no cost) in published releases; WeatherKit only in builds signed with a WeatherKit-enabled profile of your own, since its calls count against the signing team. One fetch per location, shared by all surfaces. | Regional data availability varies; minute-level precipitation and alerts are not promised everywhere. |
| **Prayer times** | AlAdhan API, for any city or the current location. | The location's IANA time zone sets the day boundary and times, independent of interface language and device time zone. Cached data; no request per minute. Stale data is never shown as today's. |
| **Music** | Apple Music and Spotify through their scripting dictionaries (Automation). YouTube and YouTube Music in Safari and Chromium browsers through the browsers' scripting support. | No private media APIs. Browser play state and controls need the browser's "Allow JavaScript from Apple Events" option. |
| **AI agents** | Claude Code, Codex, Cursor and Antigravity through their official hook (and status line) mechanisms; Codex plan limits through the documented `codex app-server`. See [AI integration](AI_INTEGRATION.md). | Status only. No transcripts or private session logs; limits are never estimated. |
| **Health checks** | HTTP(S) endpoints with expected status, interval and timeout. Secret headers live in the Keychain. | Checks run while the Mac is awake. During sleep or network loss the state is *paused / unknown*, not *down*. One incident ID is shared across widget, notch and menu bar, so alerts are never duplicated. Continuous monitoring of a sleeping Mac would need a separate cloud service. |
| **Notes** | Nova notes, plus read-only Apple Notes via scripting. | No two-way sync with Apple Notes. |
| **Calendar & to-dos** | EventKit for the calendar; to-dos are stored locally (Reminders sync is planned). | Permission-gated. |
| **Smart home** | Home Assistant, Philips Hue, Shelly, Elgato, WLED, Nanoleaf and ESPHome over the local network, with Bonjour discovery. | Local network only; no cloud account in between. |
| **Metrics** | RevenueCat, Adapty, Google Analytics 4 and Railway with the user's own keys. | Read-only. |
| **System** | CPU, memory, battery, power and network through public Mach/IOKit APIs. | No private SMC access, fan control or GPU temperature. |
| **Automation** | Modes switch by hand, by time or power source rules, or from Shortcuts (App Intents). | — |

## Defaults

| Setting | Default |
| --- | --- |
| Notch, desktop widgets, standby, WidgetKit snapshots | Off until turned on |
| Top panel on a built-in display without a notch | On (once; the user's choice is kept) |
| Top panel on external displays | Off |
| Notch modules | Music, AI, health, prayer, routines, audio, shelf, system |
| Tab bar | Detached bar below the panel |
| Health checks | 60 s interval, 10 s timeout; down after 2 consecutive failures, recovered after 2 successes |
| Prayer reminders | Per prayer, 15 minutes before; adjustable per prayer |
| Pomodoro | 25 minutes |
| Limits | 100 modes, 100 scenes per mode, 20 health endpoints |
| Language | System language (English or Turkish), English fallback |

## Out of scope

- A real macOS lock screen surface, until it can be done with official APIs and verified privacy behaviour.
- Embedding third-party WidgetKit widgets, or user-written widget code.
- A full archive manager, download manager or video downloader. The shelf extracts archives with the system `bsdtar` and only displays download progress that browsers publish.
- Medical advice or intake targets in routines.
- Automatically locking, sleeping or approving anything on the user's behalf.
