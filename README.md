# JARVIS HUD — Conky desktop interface

![JARVIS HUD desktop](docs/screenshot.png)

An arc-reactor style desktop HUD for [Conky](https://github.com/brndnmtthws/conky) 1.22 on Linux/X11:
two data panels, a satellite clock ring and a satellite calendar, all driven by one shared theme and
layout engine. Card titles, hex gauges, clock ring and load-history ribbons are drawn in Cairo
([scripts/hud.lua](scripts/hud.lua)); every text row is placed by a measured grid
([layout.lua](layout.lua)) instead of hand-tuned `voffset` spaghetti.

> The screenshot above was rendered offline in Xvfb with placeholder data — RFC 5737 test IPs
> (`203.0.113.7`, `192.0.2.10`), a fictional hostname and frozen process rows. No real hostnames,
> addresses or locations are committed to this repository.

## Panels

| Window                | Cards                                                            |
| --------------------- | ---------------------------------------------------------------- |
| `conky-left.conf`     | MEMORY · STORAGE · NETWORK · THERMALS · INFO (weather, updates, public IP) |
| `conky-right.conf`    | SYSTEM (host, kernel, uptime, status) · CPU · GPU · MONITORS (Uptime Kuma) |
| `conky-clock.conf`    | Cairo clock ring with arc-reactor styling                        |
| `conky-calendar.conf` | Month grid with week numbers and weekend highlighting            |

## Highlights

- **Single source of truth** — colours and fonts live in [theme.lua](theme.lua) (`COLORS` table,
  two font roles: Nerd Font body + Orbitron display), panel geometry and row pitch live in
  [layout.lua](layout.lua). Text rows and the Cairo layer stay aligned because both consume the
  same resolved grid.
- **Uptime Kuma integration** — the MONITORS card scrapes your LAN status page (one row per
  monitor, 24 h uptime percentage, coloured status strip). The card skips itself when the
  service is unreachable or no monitors are configured.
- **Weather** — OpenWeather when [keys.lua](keys.lua) has a key, automatic `wttr.in` fallback
  ([scripts/weather.sh](scripts/weather.sh)).
- **Colour-graded readings** — thermals turn amber at 70 °C and red at 85 °C; system status flips
  to `CPU LOAD HIGH` past 85 % CPU.
- **Offline visual harness** — `make preview` renders every panel over the wallpaper inside Xvfb
  and writes `preview*.png` (gitignored) so the layout can be verified without a live desktop.

## Requirements

- Conky **1.22+** built with Cairo and Lua support (`conky --version` should show
  `cairo` and `lua` in the built-in features)
- Fonts installed to `~/.local/share/fonts` (family names verified with `fc-list`):
  - [JetBrains Mono Nerd Font Mono](https://www.nerdfonts.com/) — body text and icons
  - [Orbitron](https://fonts.google.com/specimen/Orbitron) — Cairo titles, clock digits
- X11 session (panel placement uses `xinerama_head`, selectable per screen via `CONKY_HEAD`)
- `curl` and `jq` for weather and Uptime Kuma fetches
- For `make preview` / `make test` only: `Xvfb`, ImageMagick (`import`, `convert`), `xwininfo`

## Install

```sh
git clone https://github.com/bradgillap/conky-jarvis-hud.git ~/.config/conky
cd ~/.config/conky
cp keys.example.lua keys.lua    # then fill in your own values
make run                        # launch all four windows
# make stop                     # ...or kill them
```

Add `make run` (or `scripts/start-panels.sh`) to your desktop session's autostart to boot with
the HUD up.

### Keys (`keys.lua`)

Copied from [keys.example.lua](keys.example.lua), which documents every supported key. The file
is **gitignored — never commit it**.

| Variable            | Used by                          | Notes                                   |
| ------------------- | -------------------------------- | --------------------------------------- |
| `openweather_key`   | `scripts/weather.sh`             | OpenWeather API key (free tier works)   |
| `openweather_city_id` | `scripts/weather.sh`           | Numeric OpenWeather city id             |
| `uptime_kuma_key`   | `scripts/hud.lua` (MONITORS card) | Uptime Kuma API key                    |
| `uptime_kuma_url`   | `scripts/hud.lua`                | Base URL of your Uptime Kuma instance   |
| `uptime_kuma_slug`  | `scripts/hud.lua`                | Status page slug                        |
| `uptime_kuma_group` | `scripts/hud.lua`                | Monitor group shown on the card         |

Empty key values degrade gracefully: no key → weather falls back to `wttr.in`; no reachable
Uptime Kuma → the MONITORS card disappears.

## Customisation

| File              | Change what                                                        |
| ----------------- | ------------------------------------------------------------------ |
| [theme.lua](theme.lua)   | Palette (`COLORS`), fonts, window opacity (`own_window_argb_value`) |
| [layout.lua](layout.lua) | Panel anchors, card grid, row pitches, Kuma card sizing             |
| [conky-left.conf](conky-left.conf) / [conky-right.conf](conky-right.conf) | Which cards render and their order |
| [scripts/hud.lua](scripts/hud.lua) | Cairo widget drawing (gauges, rings, ribbons, titles)     |

Retheming only requires touching `COLORS` in `theme.lua`; changing fonts or sizes means
re-running the row measurements (see below).

### Adding or removing a mount

The STORAGE card's mounts are defined in two paired places that must stay in sync — the text
row (label, percent, sizes) and the Cairo meter bar drawn beneath it:

1. [conky-left.conf](conky-left.conf:51) — one `mount('LABEL', '/path', icon)` line per mount
2. [layout.lua](layout.lua:192) — one `{ kind = 'meter', source = 'fs /path' }` block per mount

The panel window sizes itself to its rows, so any number of mounts works with no pixel editing —
just keep both lists at the same length, in the same order. Afterwards, run
`make test && make preview`: [scripts/measure-rows.sh](scripts/measure-rows.sh) verifies the
bars still land under their labels.

Other machine-specific values live in the same two files: the network interface (`eno1`),
hwmon sensor names (`k10temp`, the NVMe indexes — see `/sys/class/hwmon`) and the GPU readings
(`nvidia-smi`, NVIDIA-only). The MONITORS card needs no editing — it skips itself when no
Uptime Kuma status page is configured.

## Development

```sh
make lint      # config + Lua lint pass
make test      # lint + console tests + Xvfb GUI harness
make preview   # render panels over the wallpaper -> preview*.png (gitignored)
```

- [scripts/test-console.sh](scripts/test-console.sh) — offline config evaluation checks
- [scripts/test-gui.sh](scripts/test-gui.sh) — boots the panels in Xvfb and asserts geometry
- [scripts/measure-rows.sh](scripts/measure-rows.sh) — compares rendered text bands against the
  layout model's expected row pitches
- [tests/known-warnings.txt](tests/known-warnings.txt) — stderr noise that `preview`/`test`
  are allowed to ignore

## Repository layout

```
├── conky-left.conf        left data panel
├── conky-right.conf       right data panel
├── conky-clock.conf       satellite clock ring
├── conky-calendar.conf    satellite calendar
├── theme.lua              colours, fonts, window settings
├── layout.lua             grid engine + Cairo row model
├── keys.lua               secrets (gitignored — copy keys.example.lua)
├── scripts/               hud.lua, weather.sh, preview/test/lint harness
├── docs/screenshot.png    README preview (placeholder data)
└── tests/                 known-warnings list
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
  [scripts/preview.sh](scripts/preview.sh:15).
