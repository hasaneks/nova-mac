# Roadmap

**English** · [Türkçe](ROADMAP.tr.md)

Where Nova is and where it's heading. The roadmap is organised by theme, not by date. Priorities shift with feedback and contributions, and anything here is open for discussion.

| Status | Meaning |
| --- | --- |
| **Planned** | Agreed direction; design or implementation is next. |
| **Exploring** | Promising, but it needs a spike or an API check before we commit. |
| **Help wanted** | Well scoped and a good place to contribute. |

---

## 1.0 — Shipped

### Notch panel
- One continuous surface attached to the physical notch: idle compact envelope, peek alerts, hover panel and expanded modules. A slim top-edge panel on displays without a notch.
- Modules: music (Apple Music, Spotify, YouTube in the browser), AI agents (Claude Code, Codex, Cursor, Antigravity), prayer times, routines, to-dos, calendar, clipboard history, shelf, audio and devices, health checks, smart home, metrics, system.
- Peek alerts for charging, devices, volume HUD, agent approvals and completions, routines and endpoint outages.
- Three tab bar layouts, per-display sizes, gestures, haptics and a **Hide details** privacy mode.

### Desktop and system widgets
- 13 desktop widget families with multiple styles, laid out per display, saved as modes and scenes.
- Mode automation by time and power source; Shortcuts actions. Shareable layout templates.
- Native WidgetKit widgets: clock, prayer, weather, system, to-dos, routines and home.

### Standby
- Full-screen pages (clock faces, prayer, weather, calendar, photos, stacks) in a rotating playlist, started manually or after idle time, with a night mode.
- The standby clock as a macOS screen saver.

### Smart home
- Home Assistant, Philips Hue, Shelly, Elgato, WLED, Nanoleaf and ESPHome over the local network, with automatic discovery, favourites and rooms.

### Tools
- Storage cleanup, app uninstaller, launcher (⌥Space), Nova lock with on-device face unlock, keyboard sounds.

### Foundations
- Light, dark and matte appearances; Liquid Glass on macOS 26 and standard materials on macOS 15.
- English and Turkish from a single string catalog.
- Local-only by design: no account, no analytics; secrets in the Keychain.

---

## Next

### Notch
| Item | Status |
| --- | --- |
| **Notification mirror.** Show incoming macOS notification banners inside the notch, with inline reply where the app offers it, through the documented Accessibility API. A spike tool exists: `scripts/AXBannerProbe` (`make ax-probe`). | Exploring |
| **More peek events**, e.g. calendar reminders, timers finishing, downloads completing, Focus changes. | Planned · Help wanted |
| **Module extension API.** A stable, documented way to add notch modules without touching the core surface. | Exploring |
| **Third-party modules.** Load community modules built on that API, sandboxed and opt-in. | Exploring |
| Notch module sets per mode. | Exploring |

### Widgets
| Item | Status |
| --- | --- |
| More styles for existing widget families. | Help wanted |
| More native WidgetKit widgets (music, AI agents, health checks). | Planned |
| More interactive WidgetKit controls (home toggles already ship). | Exploring |

### Smart home
| Item | Status |
| --- | --- |
| More local providers (for example Tasmota, LIFX, deCONZ). | Help wanted |
| Direct Matter and Apple Home control (discovered devices are currently controlled through Apple Home or Home Assistant). | Exploring |
| Sensors and climate tiles (temperature, humidity, thermostats). | Planned |

### Standby
| Item | Status |
| --- | --- |
| More pages: smart home, now playing, AI agents. | Planned |
| Different standby pages per display (today: all displays or the main one). | Planned |
| A real lock screen surface, only with official APIs and verified privacy behaviour. | Exploring |

### Distribution
| Item | Status |
| --- | --- |
| Signed and notarised builds attached to every GitHub release. | Planned |
| Automatic updates. | Planned |
| Homebrew cask. | Help wanted |
| Continuous integration: build and `make test` on every pull request. | Help wanted |

### Localisation
| Item | Status |
| --- | --- |
| More languages. All strings live in `Resources/Localizable.xcstrings`; translators are very welcome. | Help wanted |
| Right-to-left layout checks for future languages. | Planned |

### Accessibility and performance
| Item | Status |
| --- | --- |
| Full VoiceOver and keyboard pass across notch modules and Settings. | Planned · Help wanted |
| Published energy and memory measurements on reference Macs, with regression checks. | Planned |
| Lower idle cost for providers that poll (system metrics, health checks). | Help wanted |

---

## Contributing

Pick anything marked **Help wanted**, or open a [discussion](https://github.com/hasaneks/nova-mac/discussions) to propose something new. Read [CONTRIBUTING.md](CONTRIBUTING.md) to get set up. For larger items, please open an issue first so we can agree on the approach.
