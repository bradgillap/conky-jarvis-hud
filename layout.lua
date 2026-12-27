-- layout.lua — geometry of the HUD, shared by the panel files (which place text
-- rows from it) and scripts/hud.lua (which draws the Cairo graphics from it).
-- Conky runs a panel file and its lua_load script in separate Lua states, so
-- both load this file instead of sharing tables.
--
-- ROWS. Conky stacks text rows and sizes its window to fit them, so every pixel
-- of a panel belongs to a row: text rows carry the panel text, blank rows make
-- room for graphics (bars, graphs, the clock) and for the space between cards.
-- A row is never shorter than the body font's own height, but a row that holds
-- a glyph in a larger size grows. M.stretch() uses that to lengthen any row by
-- appending an invisible zero-width space in a larger size of the body font; the
-- visible glyphs stay where they would be in a plain row.
--
-- Two heights come with every stretched row (theme.row_metrics): the drawn
-- pitch, where the next row's text lands, and the window pitch, which conky
-- adds to the window height. The first positions everything; the second is
-- what scripts/hud.lua checks the real window against.
--
-- CONFIG. The panel specs are built from config.lua: the STORAGE meters follow
-- config.drives, the THERMALS rows follow config.sensors.thermals, the process
-- lists follow config.processes, and M.placement() turns config.placement into
-- each window's alignment and gaps. M.panel(name) is the one call a panel file
-- makes for its conky.config.

local directory = debug.getinfo(1, 'S').source:match('^@(.*/)')
local theme = dofile(directory .. 'theme.lua')
local config = theme.config
local metrics = theme.row_metrics

local M = {}

M.panel_width = theme.panel_width   -- conky's window is 10 px wider than this
M.window_extra = 10
M.margin = 14             -- text inset inside a card, left and right
M.glyph_center = metrics.glyph_center
M.frame_inset = 2         -- card frames run nearly the full window width
M.frame_pad_bottom = 10   -- frame ends this far below the last row (= window margin)

-- Card chrome above the first row, all drawn by hud.lua: the title in the display
-- font, its underline, and the room the title keeps from the first item.
M.title_zone = 36         -- frame top to the first row
M.title_center = 17       -- y of the title text centre within the zone
M.title_underline = 28    -- y of the underline within the zone
M.title_inset = 12        -- title text starts this far in; a bullet fills the gap
M.card_gap = 76           -- blank row before every card; frame-to-frame gap is
                           -- card_gap - title_zone - frame_pad_bottom

-- Row pitches in drawn pixels. 'text' rows are plain rows; 'air' rows hold
-- icons or a label that sits above a bar; 'bar' rows hold a meter bar.
M.pitch = { text = metrics.row, air = 30, bar = 25 }
M.line_height = M.pitch.text

-- Font size whose stretch row has the given drawn pitch; nil for plain rows.
local stretch_size_for = {}
for size, heights in pairs(metrics.stretch) do
    stretch_size_for[heights.drawn] = size
end

-- Markup that makes the current conky row `pitch` pixels tall. The family is
-- spelled out: an empty family would resolve to fontconfig's default font.
function M.stretch(pitch)
    local size = stretch_size_for[pitch]
    if size == nil then return '' end
    return ('${font %s:size=%d}\u{200B}${font}'):format(theme.fonts.body, size)
end

-- What conky adds to the window height for a row of this pitch.
function M.window_pitch(pitch)
    local size = stretch_size_for[pitch]
    return size and metrics.stretch[size].size or metrics.row
end

-- Dial satellites scale with config.placement.satellites.<name>.size: every
-- number token and every radius list multiplies by it (1 = default, 2 = double,
-- 3 = triple), so the ring and the window grow together. The window keeps its
-- anchor at the data panel and grows toward the screen centre, and anything
-- stacked below a dial is re-centred on its axis (see M.placement).
local function satellite_size(name)
    local satellites = config.placement and config.placement.satellites or {}
    return math.max(1, math.floor(tonumber(satellites[name] and satellites[name].size) or 1))
end

local function scaled(tokens, size)
    local out = {}
    for key, value in pairs(tokens) do
        if type(value) == 'table' then
            local list = {}
            for i, item in ipairs(value) do list[i] = item * size end
            out[key] = list
        elseif type(value) == 'number' then
            out[key] = value * size
        else
            out[key] = value
        end
    end
    out.size = size
    return out
end

-- Clock block: rings only, the digits and date are drawn inside them by
-- hud.lua. The block is whole text rows tall.
M.clock = scaled({
    outer = 112,           -- tick ring, outer radius
    tick_inner = 104,
    minute_radius = 90,
    hour_radius = 74,
    time_size = 30,
    time_offset = -6,      -- digits sit this far above the centre
    seconds_size = 12,
    seconds_offset = 24,   -- the seconds sit this far below the digits
    date_size = 9,
    date_offset = 46,      -- the date line's distance below the centre
    glow_pad = 24,         -- the glow reaches this far past the hour ring
    pad = 8,               -- clear space around the tick ring
}, satellite_size('clock'))

-- Arc reactor block (the reactor satellite): an outer tick ring lit by memory,
-- three progress arcs (CPU, GPU, RAM), ten rotating paddles lit by thread
-- groups around a glowing core that shows the CPU load. The ring is whole text
-- rows tall; a caption zone under it names the reactor.
M.reactor = scaled({
    outer = 112,           -- tick ring, outer radius
    tick_inner = 104,
    rings = { 96, 89, 82 },  -- progress arcs: CPU, GPU, RAM (outermost first)
    paddle_outer = 76,
    paddle_inner = 44,
    core = 30,             -- the glowing centre
    core_inset = 7,        -- the inner core ring sits this far inside it
    value_size = 22,       -- Cairo pixels for the core number
    value_offset = -3,     -- the number sits this far above the centre
    label_offset = 15,     -- the CPU label sits this far below the number
    caption_size = 9,
    caption_zone = 26,     -- room under the ring for the caption
    glow_pad = 40,         -- the glow reaches this far past the core
    pad = 8,
}, satellite_size('reactor'))
M.reactor.paddles = 10     -- paddle count: never scaled

-- Hexagonal ring gauge: a pointy-top hexagon on the left of its three rows with
-- text rows to its right.
M.hexgauge = {
    center_x = M.margin + 36,
    radius = 32,
    text_offset = 84,
}

-- Segmented block meters (full width) and the slimmer bars on the right half
-- of a text row (thermals, heartbeat strips).
M.meter = { blocks = 34, block_width = 8, gap = 2, height = 12, top = 8 }
M.row_bar = { x = 200, blocks = 26, block_width = 4, gap = 2, height = 10 }

-- MISSIONS card (Vikunja): one row per task, a priority bullet drawn by hud.lua
-- to the left of the text, so the rows start M.tasks.inset further in. The
-- row count is known after M.configure() fetched the feed.
M.tasks = { max_rows = 6, rows = 0, items = {}, summary = {}, configured = false, inset = 18 }

-- Block kinds and their rows, each named by its pitch. 'lines', 'thermals',
-- 'heartbeats' and 'tasks' take their pitch from the block spec ('text' unless
-- set) and their row count from `count`, `sources`, the number of Uptime Kuma
-- monitors or the number of fetched tasks.
local BLOCK_PITCHES = {
    hexgauge = { 'air', 'air', 'air' },
    meter = { 'air', 'bar' },
    sparkline = { 'text', 'text' },
    ribbon = { 'text', 'text', 'text' },
    equalizer = { 'text', 'text' },
}

-- Extra left inset of a block's text rows, beyond the margin: hex gauge rows
-- start beside the gauge, task rows leave room for the priority bullet.
local BLOCK_INSETS = {
    hexgauge = M.hexgauge.text_offset,
    tasks = M.tasks.inset,
}

local function repeated(count, value)
    local list = {}
    for i = 1, count do list[i] = value end
    return list
end

local function pitch_of(name)
    return assert(M.pitch[name], 'unknown row pitch ' .. tostring(name))
end

-- Returns the drawn pitches of a block's rows; empty when the block has nothing
-- to show (no monitors, no tasks) or while its `when` predicate is false. A
-- card whose blocks are all empty is dropped by M.resolve().
local function block_pitches(block_spec)
    local kind = block_spec.kind
    if block_spec.when and not block_spec.when() then return {} end
    if kind == 'lines' then
        return repeated(block_spec.count, pitch_of(block_spec.pitch or 'text'))
    end
    if kind == 'thermals' then
        return repeated(#block_spec.sources, pitch_of(block_spec.pitch or 'text'))
    end
    if kind == 'heartbeats' then
        return repeated(M.uptime_kuma.rows, pitch_of(block_spec.pitch or 'text'))
    end
    if kind == 'tasks' then
        return repeated(M.tasks.rows, pitch_of(block_spec.pitch or 'text'))
    end
    local names = assert(BLOCK_PITCHES[kind], 'unknown block kind ' .. tostring(kind))
    local pitches = {}
    for i, name in ipairs(names) do
        pitches[i] = pitch_of(name)
    end
    return pitches
end

-- Rows of a block that carry panel text (the rest are drawn by hud.lua).
local function block_text_rows(block_spec)
    local kind = block_spec.kind
    if kind == 'lines' or kind == 'thermals' or kind == 'heartbeats' or kind == 'tasks' then
        return #block_pitches(block_spec)
    end
    return ({ hexgauge = 3, meter = 1 })[kind] or 0
end

-- Panel structures, built from config.lua. Card titles are drawn by hud.lua in
-- the display font; each card is a gap row, a title zone and its blocks;
-- `pitch = 'air'` marks rows with icons or a label above a bar. A data panel
-- has a `side` ('left' / 'right'); the rest are satellites: narrow windows
-- beside the data panels, nearer the middle of the screen.

-- STORAGE: one meter per configured drive, then the disk I/O label and graph.
local function storage_blocks()
    local blocks = {}
    for _, drive in ipairs(config.drives) do
        table.insert(blocks, { kind = 'meter', source = 'fs ' .. drive.path })
    end
    table.insert(blocks, { kind = 'lines', count = 1, pitch = 'air' })
    table.insert(blocks, { kind = 'sparkline', source = 'diskio' })
    return blocks
end

-- THERMALS: one row per configured sensor, each with its mini bar.
local function thermal_sensors()
    local list = {}
    for _, row in ipairs(config.sensors.thermals) do
        table.insert(list, row.sensor)
    end
    return list
end

-- The MISSIONS card exists only while Vikunja is linked (keys.lua): without it
-- every block is hidden, the card is dropped and the window is an empty,
-- transparent strip. Switch the panel off in config.lua to not run it at all.
local function missions_linked()
    return M.tasks.configured
end

local processes = config.processes

M.panels = {
    right = {
        name = 'right',
        side = 'right',
        cards = {
            { title = 'S Y S T E M', blocks = { { kind = 'lines', count = 4, pitch = 'air' } } },
            {
                title = 'C P U',
                blocks = {
                    { kind = 'hexgauge', source = 'cpu' },
                    { kind = 'equalizer' },
                    { kind = 'lines', count = 1, pitch = 'air' },
                    { kind = 'ribbon', source = 'cpu' },
                    { kind = 'lines', count = 1 },
                    { kind = 'lines', count = processes },
                },
            },
            {
                title = 'G P U',
                blocks = {
                    { kind = 'hexgauge', source = 'gpu' },
                    { kind = 'lines', count = 3, pitch = 'air' },
                    { kind = 'sparkline', source = 'gpu' },
                    { kind = 'lines', count = 1, pitch = 'air' },
                },
            },
            {
                title = 'M O N I T O R S',
                blocks = { { kind = 'heartbeats', pitch = 'air' } },
            },
        },
    },
    left = {
        name = 'left',
        side = 'left',
        cards = {
            {
                title = 'M E M O R Y',
                blocks = {
                    { kind = 'hexgauge', source = 'mem' },
                    { kind = 'meter', source = 'swap' },
                    { kind = 'lines', count = 1, pitch = 'air' },
                    { kind = 'lines', count = processes },
                },
            },
            { title = 'S T O R A G E', blocks = storage_blocks() },
            {
                title = 'N E T W O R K',
                blocks = {
                    { kind = 'lines', count = 2, pitch = 'air' },
                    { kind = 'sparkline', source = 'net' },
                    { kind = 'lines', count = 2, pitch = 'air' },
                },
            },
            { title = 'T H E R M A L S', blocks = { { kind = 'thermals', pitch = 'air', sources = thermal_sensors() } } },
            { title = 'I N F O', blocks = { { kind = 'lines', count = 3, pitch = 'air' } } },
        },
    },
    clock = {
        name = 'clock',
        width = 260 * M.clock.size,
        clock = true,
        chrome = false,      -- the ring alone: no honeycomb fill, no brackets
        cards = {},
    },
    calendar = {
        name = 'calendar',
        width = 300,
        cards = {
            {
                title = 'C A L E N D A R',
                blocks = {
                    { kind = 'lines', count = 1, pitch = 'air' },
                    { kind = 'lines', count = 7 },
                },
            },
        },
    },
    reactor = {
        name = 'reactor',
        width = 260 * M.reactor.size,
        reactor = true,
        chrome = false,      -- the ring alone
        cards = {},
        -- The dial reads these histories but has no block that names them, so
        -- the panel lists them itself: hud.lua samples them every update.
        sources = { 'cpu', 'gpu', 'mem' },
    },
    -- A summary line, up to max_rows tasks, and a meter of today's completed
    -- tasks (the meter's source is the Lua-side task feed).
    missions = {
        name = 'missions',
        width = 300,
        cards = {
            {
                title = 'M I S S I O N S',
                blocks = {
                    { kind = 'lines', count = 1, pitch = 'air', when = missions_linked },
                    { kind = 'tasks', pitch = 'air' },
                    { kind = 'meter', source = 'tasks', when = missions_linked },
                },
            },
        },
    },
}

-- Placement -------------------------------------------------------------------
-- Where a window sits: { alignment, gap_x, gap_y } — what theme.panel() takes.
-- A data panel hugs its screen edge; a satellite sits beside a data panel on
-- its configured side, or under the satellite it is stacked below.

local function window_width(spec)
    return (spec.width or M.panel_width) + M.window_extra
end

function M.placement(name)
    local spec = assert(M.panels[name], 'no panel named ' .. tostring(name))
    local settings = config.placement
    if spec.side then
        return { alignment = 'top_' .. spec.side, gap_x = settings.edge_gap, gap_y = settings.top_gap }
    end
    local satellite = settings.satellites[name] or {}
    local side = satellite.side or 'left'
    local gap_y = settings.top_gap
    local gap_x = settings.edge_gap + window_width(M.panels[side]) + settings.satellite_gap
    if satellite.below and theme.enabled(satellite.below) then
        local above = M.placement(satellite.below)
        gap_y = above.gap_y + M.resolve(M.panels[satellite.below]).height + settings.satellite_gap
        -- stay on the axis of the panel stacked below: with a size-2 clock the
        -- reactor keeps its centre instead of holding the old fixed column
        gap_x = above.gap_x + (window_width(M.panels[satellite.below]) - window_width(spec)) / 2
    end
    return { alignment = 'top_' .. side, gap_x = gap_x, gap_y = gap_y }
end

-- The complete conky.config of a panel: conky.config = layout.panel('clock')
function M.panel(name)
    M.configure(theme.keys)
    local spec = assert(M.panels[name], 'no panel named ' .. tostring(name))
    return theme.panel(M.placement(name), name, spec.width)
end

-- Network ---------------------------------------------------------------------
-- The interface every network reading uses: config.network.interface, or the
-- port that owns the default route (/proc/net/route). Resolved once per state.
local interface

function M.interface()
    if interface == nil then
        interface = config.network.interface
        if interface == nil then
            interface = 'lo'
            local routes = io.open('/proc/net/route')
            if routes then
                for line in routes:lines() do
                    local device = line:match('^(%S+)%s+00000000%s')
                    if device then interface = device end
                end
                routes:close()
            end
        end
    end
    return interface
end

-- Services --------------------------------------------------------------------
-- Feeds whose row counts shape a panel are fetched once per Lua state before
-- any text is placed (M.configure). scripts/tasks.sh caches the Vikunja feed
-- for a minute, so every panel file and hud.lua share one request.

-- Uptime Kuma: the MONITORS card has one row per monitor, so its height must be
-- known when the panel is laid out. The public status page lists the monitors;
-- the services table (theme.keys) names the instance and optionally one group to
-- show. Without a URL, or when the page cannot be fetched, the card is hidden.
M.uptime_kuma = { max_rows = 7, rows = 0, monitors = {} }

local function shell(command)
    local pipe = io.popen(command .. ' 2>/dev/null')
    if pipe == nil then return '' end
    local output = pipe:read('*a')
    pipe:close()
    return output
end

-- Returns the monitors of the status page in page order, as
-- { id = '12', name = 'Network' }; group filters on the group name.
function M.parse_status_page(json, group)
    local monitors = {}
    local groups = json:match('"publicGroupList":(%b[])') or ''
    for group_json in groups:gmatch('%b{}') do
        local name = group_json:match('"name":"([^"]*)"')
        local list = group_json:match('"monitorList":(%b[])') or ''
        if group == nil or name == group then
            for monitor_json in list:gmatch('%b{}') do
                local id = monitor_json:match('"id":(%d+)')
                local monitor_name = monitor_json:match('"name":"([^"]*)"')
                if id and monitor_name then
                    table.insert(monitors, { id = id, name = monitor_name })
                end
            end
        end
    end
    return monitors
end

-- The status page itself and its recent heartbeats live under different paths.
function M.uptime_kuma_urls(services)
    local base = assert(services.uptime_kuma_url, 'no uptime_kuma_url')
    local slug = services.uptime_kuma_slug or 'public'
    return base .. '/api/status-page/' .. slug, base .. '/api/status-page/heartbeat/' .. slug
end

-- Vikunja: scripts/tasks.sh prints a summary line then one line per task, all
-- tab-separated (the script replaces tabs and newlines inside titles):
--   open  due_today  late  due_total  done_today
--   index  title  priority  due_epoch  state      (state: late|today|soon|none)
function M.parse_tasks(output)
    local summary = { open = 0, due_today = 0, late = 0, due_total = 0, done_today = 0 }
    local items = {}
    local first = true
    for line in output:gmatch('[^\n]+') do
        local fields = {}
        for field in (line .. '\t'):gmatch('(.-)\t') do
            fields[#fields + 1] = field
        end
        if first then
            first = false
            summary.open = tonumber(fields[1]) or 0
            summary.due_today = tonumber(fields[2]) or 0
            summary.late = tonumber(fields[3]) or 0
            summary.due_total = tonumber(fields[4]) or 0
            summary.done_today = tonumber(fields[5]) or 0
        else
            table.insert(items, {
                index = fields[1] or '',
                title = fields[2] or '',
                priority = tonumber(fields[3]) or 0,
                due = tonumber(fields[4]) or 0,
                state = fields[5] or 'none',
            })
        end
    end
    return summary, items
end

local configured

-- Reads the feeds once per Lua state. services is theme.keys.
function M.configure(services)
    if configured then return end
    configured = true
    M.services = services or {}
    M.uptime_kuma.rows = 0
    M.uptime_kuma.monitors = {}
    if M.services.uptime_kuma_url then
        local page_url = M.uptime_kuma_urls(M.services)
        M.uptime_kuma.monitors = M.parse_status_page(shell("curl -s -m 10 '" .. page_url .. "'"),
            M.services.uptime_kuma_group)
        M.uptime_kuma.rows = math.min(#M.uptime_kuma.monitors, M.uptime_kuma.max_rows)
    end
    local missions = config.services.missions or {}
    M.tasks.max_rows = missions.max_rows or M.tasks.max_rows
    M.tasks.rows, M.tasks.items = 0, {}
    M.tasks.configured = M.services.vikunja_url ~= nil and M.services.vikunja_token ~= nil
    if M.tasks.configured then
        local output = shell("'" .. directory .. "scripts/tasks.sh'")
        M.tasks.summary, M.tasks.items = M.parse_tasks(output)
        M.tasks.rows = math.min(#M.tasks.items, M.tasks.max_rows)
    end
end

-- Turns a panel spec into rows with pitches and pixel rectangles. Cards whose
-- blocks all resolved to zero rows (no monitors to show) are dropped.
--
-- resolved.rows is the panel's conky.text one entry per row, each with its
-- drawn pitch, its top and its window pitch. Blocks reference rows by index,
-- numbered in the order the panel text carries them, so new_text() can lay
-- them out blind.
function M.resolve(spec)
    local resolved = {
        name = spec.name,
        window_width = window_width(spec),
        chrome = spec.chrome ~= false,
        sources = spec.sources,
        rows = {},
        cards = {},
    }
    local bottom = 0          -- drawn: top of the next row
    local window_bottom = 0   -- what conky will count for the window height

    -- Appends rows of the given pitches; returns the index of the first.
    local function add_rows(pitches)
        local first = #resolved.rows + 1
        for _, pitch in ipairs(pitches) do
            resolved.rows[#resolved.rows + 1] = { pitch = pitch, y = bottom, window = M.window_pitch(pitch) }
            bottom = bottom + pitch
            window_bottom = window_bottom + M.window_pitch(pitch)
        end
        return first
    end

    local function close_block(block, block_spec, pitches)
        block.kind = block_spec.kind
        block.source = block_spec.source
        block.sources = block_spec.sources
        block.pitches = pitches
        block.height = bottom - block.y
        block.text_rows = block_text_rows(block_spec)
        block.inset = M.margin + (block_spec.inset or BLOCK_INSETS[block.kind] or 0)
        block.row_tops = { block.y }
        for i = 2, #pitches do
            block.row_tops[i] = block.row_tops[i - 1] + pitches[i - 1]
        end
    end

    -- A dial satellite (clock, reactor) is a round drawing on a block of whole
    -- text rows: resolved.<kind> = { y, height, center_y, caption_y }.
    local function add_dial(kind, tokens)
        local diameter = 2 * (tokens.outer + tokens.pad)
        local height = math.ceil((diameter + (tokens.caption_zone or 0)) / M.line_height) * M.line_height
        resolved[kind] = {
            y = 0,
            height = height,
            center_y = diameter / 2,
            caption_y = diameter + (tokens.caption_zone or 0) / 2,
        }
        add_rows(repeated(height / M.line_height, M.pitch.text))
    end

    if spec.clock then add_dial('clock', M.clock) end
    if spec.reactor then add_dial('reactor', M.reactor) end
    for _, card_spec in ipairs(spec.cards or {}) do
        local planned = {}
        for _, block_spec in ipairs(card_spec.blocks) do
            local pitches = block_pitches(block_spec)
            if #pitches > 0 then
                table.insert(planned, { spec = block_spec, pitches = pitches })
            end
        end
        if #planned > 0 then
            local card = { title = card_spec.title, blocks = {} }
            add_rows({ M.card_gap })
            card.x = M.frame_inset
            card.y = bottom - M.title_zone
            card.title_center = card.y + M.title_center
            card.width = resolved.window_width - 2 * M.frame_inset
            for _, item in ipairs(planned) do
                local block = { x = M.margin, y = bottom, width = resolved.window_width - 2 * M.margin }
                block.row = add_rows(item.pitches)
                close_block(block, item.spec, item.pitches)
                table.insert(card.blocks, block)
            end
            card.height = bottom + M.frame_pad_bottom - card.y
            table.insert(resolved.cards, card)
        end
    end
    -- drawn_height is where the panel's own drawing ends; conky's window is
    -- taller (resolved.height) because of the window pitches of stretched rows.
    resolved.drawn_height = bottom + M.frame_pad_bottom
    resolved.height = window_bottom + M.frame_pad_bottom
    return resolved
end

-- Builds conky.text one row at a time so text lands exactly where layout.lua
-- says; rows nobody claims stay blank. Every row is stretched to its pitch.
function M.new_text(resolved)
    local texts = {}
    local builder = {}

    local function put(row, text)
        assert(texts[row] == nil, 'row ' .. row .. ' already carries text')
        texts[row] = text
    end

    function builder:card(index, lines)
        local card = assert(resolved.cards[index], 'no card ' .. tostring(index))
        local cursor = 0
        local function next_line()
            cursor = cursor + 1
            return assert(lines[cursor], card.title .. ': not enough text lines')
        end
        for _, block in ipairs(card.blocks) do
            -- gauge and task rows start further in (block.inset); every row
            -- starts at the margin
            for i = 1, block.text_rows do
                put(block.row + i - 1, ('${goto %d}%s'):format(block.inset, next_line()))
            end
        end
        assert(cursor == #lines, card.title .. ': ' .. (#lines - cursor) .. ' unused text lines')
        return self
    end

    function builder:done()
        local out = {}
        for i, row in ipairs(resolved.rows) do
            out[i] = (texts[i] or '') .. M.stretch(row.pitch)
        end
        -- conky drops a last line that is empty and unterminated, and a
        -- lua_parse that ends the buffer loses the character after it
        return table.concat(out, '\n') .. '\n'
    end

    return builder
end

return M
