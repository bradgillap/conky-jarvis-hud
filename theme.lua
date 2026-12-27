-- theme.lua — shared settings, colours, fonts and measured row facts for the
-- conky windows in this directory, plus the loaders for the two user files:
-- config.lua (this machine: drives, sensors, placement) and keys.lua (secrets).
--
-- Machine: AMD Ryzen 9 7950X, RTX 3080 Ti, Debian 13, GNOME Wayland + XWayland
-- Wallpaper: the-iron-man-chronicles-71-2560x1440.jpg — Iron Man is centred, so
-- the HUD is two data panels (conky-left.conf, conky-right.conf) with the
-- clock, calendar, reactor and missions cards as satellites beside them, all
-- drawn on every monitor by scripts/start-panels.sh.
--
-- Retheming: change only the COLORS table here. Setting up a new machine:
-- change only config.lua. Changing fonts means re-running
-- scripts/measure-rows.sh and updating theme.row_metrics. Panel files are
-- content only and take every setting from theme.panel(); scripts/hud.lua reads
-- the same colours and fonts. Design summary: .roo/skills/hud-ui-language/SKILL.md

local DIRECTORY = os.getenv('HOME') .. '/.config/conky/'
local PANEL_WIDTH = 360

local theme = {}
theme.directory = DIRECTORY
theme.panel_width = PANEL_WIDTH

-- Loads a sibling module by absolute path: conky has no config-relative path and
-- the test harness copies panel files to /tmp before running them.
function theme.load(name)
    return dofile(DIRECTORY .. name)
end

-- Loads an optional module; a missing file means "feature off", not an error.
-- A file that exists but fails to load is reported, never silently ignored.
function theme.load_optional(name)
    local path = DIRECTORY .. name
    local file = io.open(path)
    if file == nil then
        return {}
    end
    file:close()
    local ok, module = pcall(dofile, path)
    if not ok then
        io.stderr:write('conky: theme.lua: ' .. name .. ' failed to load: ' .. tostring(module) .. '\n')
        return {}
    end
    if type(module) ~= 'table' then
        io.stderr:write('conky: theme.lua: ' .. name .. ' must return a table\n')
        return {}
    end
    return module
end

-- Returns the table if it is one, else {} — a user file may omit anything.
local function table_or_empty(value)
    return type(value) == 'table' and value or {}
end

-- THIS MACHINE: config.lua (see the file for every option). A missing or
-- broken file leaves the defaults below, so the HUD still comes up.
local DEFAULTS = {
    panels = {},
    placement = { monitors = nil, top_gap = 50, edge_gap = 40, satellite_gap = 40, satellites = {} },
    drives = {},
    network = {},
    sensors = { thermals = {} },
    thresholds = { warn = 70, critical = 85, warn_percent = 80, critical_percent = 92, cpu_load = 85 },
    processes = 3,
    cpu_threads = nil,        -- nil = nproc
    services = {},
}
local user = table_or_empty(theme.load_optional('config.lua'))
theme.config = {}
for key, value in pairs(user) do
    theme.config[key] = value            -- keep every user key, defaults only fill gaps
end
for section, default in pairs(DEFAULTS) do
    if theme.config[section] == nil then
        theme.config[section] = default
    elseif type(default) == 'table' then
        theme.config[section] = table_or_empty(theme.config[section])
        for key, item in pairs(default) do
            if theme.config[section][key] == nil then
                theme.config[section][key] = item
            end
        end
    end
end
theme.thresholds = table_or_empty(theme.config.thresholds)

-- True when config.lua keeps a window switched on (missing entry = off).
function theme.enabled(name)
    local setting = theme.config.panels[name]
    return setting == true or (setting == nil and (name == 'left' or name == 'right'))
end

-- COLORS — sampled from the Iron Man wallpaper.
-- accent = arc-reactor cyan; amber = sparks and warnings; muted = smoke grey-blue
-- labels; track = dim outlines and empty meter blocks; red = criticals.
local COLORS = {
    text = '#dfe9ed',
    accent = '#7cc9e8',
    muted = '#8fa1ab',
    track = '#1e3440',
    amber = '#e8a44c',
    red = '#b03a2e',
}
theme.colors = COLORS

-- 0..1 r, g, b for Cairo drawing in scripts/hud.lua.
function theme.rgb(name)
    local hex = assert(COLORS[name], 'unknown colour ' .. tostring(name))
    return tonumber(hex:sub(2, 3), 16) / 255,
        tonumber(hex:sub(4, 5), 16) / 255,
        tonumber(hex:sub(6, 7), 16) / 255
end

-- TYPOGRAPHY. Two roles. The body font carries every conky text row including
-- the Nerd Font icons in them, so it must be a Nerd Font; the display font is
-- what scripts/hud.lua draws itself: card titles, clock digits, gauge numbers.
-- Both are user fonts installed in ~/.local/share/fonts:
--   JetBrainsMono Nerd Font Mono — https://github.com/ryanoasis/nerd-fonts/releases (JetBrainsMono.tar.xz)
--   Orbitron                      — Google Fonts (Orbitron[wght].ttf, variable; Bold is used)
-- Verify family names with: fc-list | grep -i <name>
theme.fonts = {
    body = 'JetBrainsMono Nerd Font Mono',
    display = 'Orbitron',
}
theme.body_font_size = 12
theme.display_font_size = 13    -- Cairo pixels for card titles; the clock sets its own sizes

-- Row metrics of the body font at 96 dpi, measured by scripts/measure-rows.sh;
-- re-run it after changing theme.fonts.body or theme.body_font_size.
--   row          conky's plain row height, in pixels
--   glyph_center y of the glyph centre within a plain row
--   stretch      per font size: a row that holds a glyph in that size grows.
--                conky credits the window with the font's full height (`size`)
--                but only advances the text by the font's ascent plus the body
--                descent (`drawn`), so layout.lua needs both.
theme.row_metrics = {
    row = 22,
    glyph_center = 15,
    stretch = {
        [14] = { drawn = 25, size = 26 },
        [18] = { drawn = 30, size = 33 },
        [52] = { drawn = 76, size = 92 },
    },
}

-- Text markup shared by the panel files: a muted label and a Nerd Font icon
-- in the accent colour, each followed by a space.
function theme.muted(label)
    return '${color2}' .. label .. '${color} '
end

function theme.icon(codepoint)
    return '${color1}' .. utf8.char(codepoint) .. '${color} '
end

-- Degrees coloured by the reading, for conky variables evaluated in the panel
-- text (scripts/hud.lua does the same in Lua for its own readings).
-- variable is a complete conky variable such as '${hwmon k10temp temp 1}'.
function theme.temperature(variable)
    local t = theme.thresholds
    return '${if_match ' .. variable .. ' >= ' .. t.critical .. '}${color6}${else}${if_match ' .. variable
        .. ' >= ' .. t.warn .. '}${color4}${else}${color}${endif}${endif}' .. variable .. 'C${color}'
end

-- Optional API keys live in keys.lua (see keys.example.lua); absent = none.
theme.keys = theme.load_optional('keys.lua')

-- Complete conky.config for one panel. placement is { alignment, gap_x, gap_y }
-- from layout.placement(); draw_hook names the conky_<draw_hook>() function in
-- scripts/hud.lua that paints the panel and becomes the window title, so
-- scripts/preview.sh can tell windows apart. width defaults to PANEL_WIDTH;
-- the satellites are narrower.
function theme.panel(placement, draw_hook, width)
    return {

        -- OUTPUT TARGET -----------------------------------------------------
        -- GNOME Mutter has no wlr-layer-shell, so native Wayland output does not
        -- position correctly. XWayland is deliberate; do not switch to wayland.
        out_to_wayland = false,
        out_to_x = true,

        -- WINDOW AND PANEL --------------------------------------------------
        -- ARGB gives the translucent dark panel that blends with the wallpaper.
        -- 100 keeps text readable while the wallpaper stays visible.
        own_window = true,
        own_window_class = 'Conky',
        own_window_title = 'conky-' .. draw_hook,
        own_window_type = 'desktop',
        own_window_transparent = true,
        own_window_argb_visual = true,
        own_window_argb_value = 100,
        own_window_hints = 'undecorated,below,sticky,skip_taskbar,skip_pager',
        double_buffer = true,

        -- POSITION AND SIZE -------------------------------------------------
        -- PANEL_WIDTH is also layout.lua's grid width. CONKY_HEAD selects the
        -- monitor (Xinerama head index: 0 = primary DP-4, 1 = DP-3 here) so
        -- scripts/start-panels.sh can put the HUD on every screen.
        alignment = placement.alignment,
        gap_x = placement.gap_x,
        gap_y = placement.gap_y,
        xinerama_head = tonumber(os.getenv('CONKY_HEAD') or '0'),
        minimum_width = width or PANEL_WIDTH,
        maximum_width = width or PANEL_WIDTH,
        minimum_height = 0,

        -- PERFORMANCE -------------------------------------------------------
        -- 1s updates make the clock rings tick every second. execi intervals are
        -- counted in update cycles, so an interval of 4 means every 4s here.
        update_interval = 1.0,
        cpu_avg_samples = 2,
        net_avg_samples = 2,
        no_buffers = true,
        temperature_unit = 'celsius',
        -- Note: conky 1.22 has no fs_update_interval; fs_* values refresh on
        -- every update. Network mounts are wrapped in if_mounted (see
        -- config.lua drives) so an offline NAS is never polled.

        -- CAIRO GRAPHICS ----------------------------------------------------
        -- Scripts loaded here run in their own Lua state; they read geometry
        -- from layout.lua rather than from the panel files.
        lua_load = DIRECTORY .. 'scripts/hud.lua',
        lua_draw_hook_pre = draw_hook,

        -- TYPOGRAPHY --------------------------------------------------------
        -- If text renders as boxes, the family string is wrong — fix before
        -- changing anything else. Icons in the panel text are Nerd Font glyphs
        -- from this same family; codepoints are listed in plans/03.
        use_xft = true,
        font = theme.fonts.body .. ':size=' .. theme.body_font_size,

        -- COLORS ------------------------------------------------------------
        -- color1 accent, color2 muted labels, color3 track, color4 amber,
        -- color5 graph high-end, color6 red (criticals).
        default_color = COLORS.text,
        color1 = COLORS.accent,
        color2 = COLORS.muted,
        color3 = COLORS.track,
        color4 = COLORS.amber,
        color5 = COLORS.accent,
        color6 = COLORS.red,
        draw_shades = false,
        draw_outline = false,
        draw_borders = false,
        draw_graph_borders = false,
    }
end

return theme
