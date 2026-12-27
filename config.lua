-- config.lua — the one file to edit when setting the HUD up on a new machine.
-- Everything about THIS desktop lives here; nothing else needs touching:
--
--   drives      STORAGE card: one meter + one row per filesystem (any number)
--   network     the port the NETWORK card watches (nil = the default route's)
--   sensors     THERMALS rows and the CPU card's TEMP reading
--   placement   which monitors, how far from the edges, where satellites stack
--   thresholds  when readings turn amber and red
--   panels      which windows exist — set one to false to drop it
--   services    tuning for the optional feeds (secrets live in keys.lua)
--
-- Colours and fonts are in theme.lua, geometry in layout.lua, drawing in
-- scripts/hud.lua. scripts/lint-config.sh checks every path, sensor and
-- interface named here against the running system (make lint).
--
-- Values are Lua: quote strings, numbers are bare, nil means "off / auto".

return {

    -- WINDOWS ------------------------------------------------------------------
    -- Each entry is one conky window (conky-<name>.conf). The data panels are
    -- 'left' and 'right'; everything else is a satellite beside them.
    panels = {
        left = true,
        right = true,
        clock = true,
        calendar = true,
        reactor = true,      -- the arc-reactor core, under the clock
        missions = true,     -- Vikunja tasks, under the calendar
    },

    placement = {
        -- Xinerama heads to draw on, 0 = the primary monitor. nil = every
        -- monitor (what xrandr reports). { 0 } = primary only.
        monitors = { 0, 1 },

        top_gap = 50,         -- every window: px from the top edge
        edge_gap = 40,        -- data panels: px from the left/right edge
        satellite_gap = 40,   -- air between a data panel and its satellite,
                              -- and between two stacked satellites

        -- Satellites sit beside a data panel ('left' or 'right' side) and may
        -- stack under another satellite ('below'); a satellite whose 'below'
        -- partner is switched off sits at the top like any other.
        --
        -- 'size' scales a dial (clock, reactor): 1 = default, 2 = double,
        -- 3 = triple. The ring and the window grow together and the window
        -- keeps its anchor at the data panel, growing toward the screen centre,
        -- so it never pushes into the panel. Anything stacked below a dial is
        -- re-centred on the dial's axis. Mind the screen height when stacking
        -- large dials.
        satellites = {
            clock    = { side = 'right', size = 2 },
            calendar = { side = 'left' },
            reactor  = { side = 'right', below = 'clock' },
            missions = { side = 'left',  below = 'calendar' },
        },
    },

    -- DRIVES -------------------------------------------------------------------
    -- The STORAGE card, top to bottom. Each entry is one meter bar plus one
    -- row: icon, label, used %, used / size. 'optional' marks network mounts
    -- (CIFS, NFS, SSHFS) that may be offline: the row then reads OFFLINE in
    -- amber instead of zeros, and nothing is polled while it is unmounted.
    -- Icons are Nerd Font codepoints (plans/03-monitoring-sections.md).
    drives = {
        { label = 'ROOT',     path = '/',            icon = 0xF02CA },
        { label = 'STORAGE1', path = '/mnt/storage1', icon = 0xF048B },
        { label = 'NAS',      path = '/mnt/nas',      icon = 0xF08F3, optional = true },
    },

    -- NETWORK ------------------------------------------------------------------
    network = {
        -- nil picks the interface that owns the default route at start; set a
        -- name ('eno1', 'wlan0', 'bond0') to pin it. One interface feeds the
        -- NETWORK card (speeds, totals, address) and the throughput sparkline.
        interface = nil,
    },

    -- SENSORS ------------------------------------------------------------------
    -- A sensor is one of:
    --   'gpu'             the NVIDIA card via nvidia-smi
    --   'k10temp'         the first hwmon chip with that name, temp1
    --   'k10temp/3'       the same chip, temp3 (see /sys/class/hwmon/hwmonN/)
    --   'nvme@nvme0'      chip 'nvme' whose device is nvme0 (what lsblk shows)
    --                     — two identical chips differ only by device
    --   'nvme@nvme0/2'    ... and its temp2
    -- List the chips on this machine with: for d in /sys/class/hwmon/hwmon*;
    -- do echo "$d $(cat $d/name) $(basename $(readlink -f $d/device))"; done
    sensors = {
        cpu = 'k10temp',     -- the CPU card's TEMP reading (and its peak colour)
        thermals = {         -- one THERMALS row each, in this order
            { label = 'CPU',    icon = 0xF050F, sensor = 'k10temp' },
            { label = 'GPU',    icon = 0xF08AE, sensor = 'gpu' },
            { label = 'NVME 0', icon = 0xF02CA, sensor = 'nvme@nvme0' },
            { label = 'NVME 1', icon = 0xF02CA, sensor = 'nvme@nvme1' },
        },
    },

    -- READINGS -----------------------------------------------------------------
    thresholds = {
        warn = 70,             -- degrees: amber from here
        critical = 85,         -- degrees: red from here
        warn_percent = 80,     -- meters and gauges: amber from here
        critical_percent = 92, -- meters and gauges: red from here
        cpu_load = 85,         -- SYSTEM status flips to CPU LOAD HIGH
    },

    processes = 3,             -- rows in the CPU and MEMORY process lists
    cpu_threads = nil,         -- equalizer bars and reactor paddles; nil = nproc
    -- SERVICES -----------------------------------------------------------------
    -- Secrets (API keys, instance URLs) go in keys.lua, never here.
    services = {
        -- The MISSIONS card lists open Vikunja tasks, soonest due first (overdue
        -- before that, then by priority), and a meter of today's completions.
        missions = {
            max_rows = 6,      -- tasks shown; the card hides without Vikunja
        },
    },
}
