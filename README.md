# JARVIS HUD — Conky desktop interface

![JARVIS HUD desktop](docs/screenshot.png)

An arc-reactor style desktop HUD for [Conky](https://github.com/brndnmtthws/conky) 1.22 on Linux/X11:
two data panels, a satellite clock ring, a calendar, an animated arc-reactor dial and a Vikunja
missions card, all driven by one machine file ([config.lua](config.lua)), one shared theme
([theme.lua](theme.lua)) and one layout engine ([layout.lua](layout.lua)). Card titles, hex gauges,
clock ring, reactor and load-history ribbons are drawn in Cairo ([scripts/hud.lua](scripts/hud.lua));
every text row is placed by a measured grid instead of hand-tuned `voffset` spaghetti.

> The screenshot above was rendered offline in Xvfb with placeholder data — RFC 5737 test IPs
> (`203.0.113.7`, `192.0.2.10`), a fictional hostname and frozen process rows. No real hostnames,
> addresses or locations are committed to this repository. It predates the reactor and MISSIONS
> satellites; `make preview` renders the current six-window layout.

## Windows

| Window | Cards |
| --- | --- |
| `conky-left.conf` | MEMORY · STORAGE · NETWORK · THERMALS · INFO (weather, updates, public IP) |
| `conky-right.conf` | SYSTEM (host, kernel, uptime, status) · CPU · GPU · MONITORS (Uptime Kuma) |
| `conky-clock.conf` | Cairo clock ring with arc-reactor styling |
| `conky-calendar.conf` | Month grid with week numbers and weekend highlighting |
| `conky-reactor.conf` | The arc reactor: a core that glows with CPU load, ten paddles lit by thread groups, CPU / GPU / RAM arcs, a memory tick ring |
| `conky-missions.conf` | Open Vikunja tasks, soonest due first, with priority bullets and a today meter |

Six windows per monitor. Any of them can be switched off with one line in `config.lua`.

## Quick start (a fresh machine)

```sh
git clone https://github.com/bradgillap/conky-jarvis-hud.git ~/.config/conky
cd ~/.config/conky
make setup      # lint against your hardware + create keys.lua from the template
```

`make setup` runs [scripts/lint-config.sh](scripts/lint-config.sh), which checks every drive path,
sensor and network interface named in `config.lua` against the running system and tells you exactly
which line to fix. Edit **[config.lua](config.lua)** until it passes — it is the only file a new
machine needs:

```lua
drives = {                                   -- STORAGE card, one meter + row each
    { label = 'ROOT', path = '/', icon = 0xF02CA },
    { label = 'NAS',  path = '/mnt/nas', icon = 0xF08F3, optional = true },   -- may be offline
},
network = { interface = nil },               -- nil = the port with the default route
sensors = {
    cpu = 'k10temp',
    thermals = {                             -- THERMALS rows; 'gpu' = nvidia-smi
        { label = 'CPU',    icon = 0xF050F, sensor = 'k10temp' },
        { label = 'NVME 0', icon = 0xF02CA, sensor = 'nvme@nvme0' },  -- chip@device tells twins apart
    },
},
placement = {
    monitors = { 0, 1 },                     -- Xinerama heads; nil = every monitor
    satellites = { reactor = { side = 'right', below = 'clock' } },  -- where the satellites stack
},
```

Then fill in what you use in `keys.lua` (copied from [keys.example.lua](keys.example.lua)) and:

```sh
make preview     # render every window over the wallpaper -> preview*.png (gitignored)
make run         # launch the HUD on every configured monitor   (make stop stops it)
```

Add `make run` (or `scripts/start-panels.sh`) to your desktop session's autostart to boot with
the HUD up.

### What goes where

| File | Change what |
| --- | --- |
| [config.lua](config.lua) | **This machine**: windows on/off, drives, network port, sensors, thresholds, monitor heads, where the windows sit |
| [keys.lua](keys.lua) | Secrets and instance URLs (gitignored; template: [keys.example.lua](keys.example.lua)) |
| [theme.lua](theme.lua) | Palette (`COLORS`), fonts, window opacity (`own_window_argb_value`) |
| [layout.lua](layout.lua) | Row grid, card structure, which block kinds a card uses, spacing tokens |
| [scripts/hud.lua](scripts/hud.lua) | Cairo widget drawing (gauges, rings, ribbons, reactor, titles) and the `${lua_parse}` helpers |
| `conky-*.conf` | The text rows of each card and their order |

Retheming only requires touching `COLORS` in `theme.lua`; changing fonts or sizes means re-running
[scripts/measure-rows.sh](scripts/measure-rows.sh) and updating `theme.row_metrics`.

### Keys (`keys.lua`)

| Variable | Used by | Notes |
| --- | --- | --- |
| `openweather_key`, `openweather_city_id` | `scripts/weather.sh` | OpenWeather API key + city id (free tier works) |
| `uptime_kuma_url` (+ `uptime_kuma_slug`, `uptime_kuma_group`, `uptime_kuma_key`) | `scripts/hud.lua`, `layout.lua` (MONITORS card) | Public status page of your Uptime Kuma instance |
| `vikunja_url`, `vikunja_token` | `scripts/tasks.sh` (MISSIONS card) | Vikunja instance and a `tk_…` API token (read access is enough) |

Empty key values degrade gracefully: no key → weather falls back to `wttr.in`; no reachable
Uptime Kuma → the MONITORS card disappears; no Vikunja → the MISSIONS card disappears.

## Highlights

- **One setup file** — drives, sensors, network port, thresholds, monitors and window placement live
  in [config.lua](config.lua); the panel specs and every window's `alignment`/`gap_x`/`gap_y` are
  derived from it, and `make lint` validates it against the hardware.
- **Single source of truth** — colours and fonts in [theme.lua](theme.lua) (two font roles: Nerd
  Font body + Orbitron display), geometry in [layout.lua](layout.lua). Text rows and the Cairo layer
  stay aligned because both consume the same resolved grid.
- **Robust sensors** — a sensor is `chip`, `chip/n`, `gpu` or `chip@device`; the last form tells two
  identical hwmon chips apart (conky 1.22's `${hwmon}` cannot) and survives renumbered hwmon indexes.
- **Offline-safe mounts** — every drive row is wrapped in `if_mounted`: an offline network mount
  reads `OFFLINE` in amber instead of logging `statfs` errors every second.
- **The reactor** — a pure-Cairo arc reactor whose glow, paddle brightness and rotation follow the
  live CPU load, with GPU and RAM arcs and a memory-lit tick ring.
- **Vikunja MISSIONS** — your open tasks, soonest first, with priority bullets, due-state colours
  and a meter of today's completions; one cached API request per minute for every window.
- **Uptime Kuma integration** — the MONITORS card scrapes your LAN status page (one row per
  monitor, 24 h uptime percentage, coloured status strip).
- **Colour-graded readings** — thresholds in `config.lua` turn thermals amber and red, meters and
  gauges amber and red, and the SYSTEM status to `CPU LOAD HIGH`.
- **Offline visual harness** — `make preview` renders every panel over the wallpaper inside Xvfb
  and writes `preview*.png` (gitignored) so the layout can be verified without a live desktop.

## Requirements

- Conky **1.22+** built with Cairo and Lua support (`conky --version` should show `cairo` and `lua`)
- Fonts installed to `~/.local/share/fonts` (family names verified with `fc-list`):
  - [JetBrains Mono Nerd Font Mono](https://www.nerdfonts.com/) — body text and icons
  - [Orbitron](https://fonts.google.com/specimen/Orbitron) — Cairo titles, clock digits
- X11 session (panel placement uses `xinerama_head`, heads chosen in `config.lua`)
- `curl` and `jq` for weather, Uptime Kuma and Vikunja fetches
- For `make preview` / `make test` only: `Xvfb`, ImageMagick (`import`, `convert`), `xwininfo`

## Development

```sh
make setup      # first run: lint + keys.lua from the template
make lint       # config + Lua lint pass (validates config.lua against the hardware)
make test       # lint + console tests + Xvfb GUI harness
make preview    # render panels over the wallpaper -> preview*.png (gitignored)
```

- [scripts/lint-config.sh](scripts/lint-config.sh) — structure checks + drives, sensors, interface, monitors
- [scripts/panel-list.sh](scripts/panel-list.sh) — the windows `config.lua` enables (used by every harness)
- [scripts/test-console.sh](scripts/test-console.sh) — offline config evaluation checks
- [scripts/test-gui.sh](scripts/test-gui.sh) — boots the panels in Xvfb and asserts geometry
- [scripts/measure-rows.sh](scripts/measure-rows.sh) — compares rendered text bands against the
  layout model's expected row pitches
- [scripts/tasks.sh](scripts/tasks.sh) — the Vikunja feed, cached for a minute
- [tests/known-warnings.txt](tests/known-warnings.txt) — stderr noise that `preview`/`test`
  are allowed to ignore

## Repository layout

```
├── config.lua              THIS MACHINE: panels, placement, drives, network, sensors, thresholds
├── conky-left.conf         left data panel            conky-right.conf   right data panel
├── conky-clock.conf        satellite clock ring       conky-calendar.conf satellite calendar
├── conky-reactor.conf      satellite arc reactor      conky-missions.conf satellite Vikunja tasks
├── theme.lua               colours, fonts, window settings; loads config.lua + keys.lua
├── layout.lua              grid engine + Cairo row model + placement + feeds
├── keys.lua                secrets (gitignored — copy keys.example.lua)
├── scripts/                hud.lua, tasks.sh, weather.sh, preview/test/lint harness
├── docs/screenshot.png     README preview (placeholder data)
├── plans/                  design record (read plans/README.md first)
└── tests/                  known-warnings list
```

## Privacy

- [keys.lua](keys.lua) and `.env` are gitignored and never leave this machine.
- [docs/screenshot.png](docs/screenshot.png) is generated inside an isolated Xvfb session from a
  sanitised copy of the configuration: test-net IP addresses (RFC 5737), a fictional hostname and
  static process rows. Regenerate it yourself with `make preview` if you like.

## Credits

- **Wallpaper** — ["The Iron Man Chronicles"](https://hdqwalls.com/the-iron-man-chronicles-wallpaper)
  via [hdqwalls.com](https://hdqwalls.com), used as the backdrop for the preview render and README
  screenshot. It is included as a convenience for personal desktop use only; all artwork rights
  remain with their respective owners (the original artist and Marvel). If you fork or share this
  setup, swap in your own backdrop — any 2560×1440 image works, see `WALLPAPER` in
  [scripts/preview.sh](scripts/preview.sh).
