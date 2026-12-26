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

local directory = debug.getinfo(1, 'S').source:match('^@(.*/)')
local theme = dofile(directory .. 'theme.lua')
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

-- Clock block: rings only, the digits and date are drawn inside them by
-- hud.lua. The block is whole text rows tall.
M.clock = {
    tick_outer = 112,
    tick_inner = 104,
    minute_radius = 90,
    hour_radius = 74,
    time_size = 30,
    seconds_size = 12,
    date_offset = 46,
    pad = 8,               -- clear space around the tick ring
}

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

-- Block kinds and their rows, each named by its pitch. 'lines', 'thermals' and
-- 'heartbeats' take their pitch from the block spec ('text' unless set) and
-- their row count from `count`, `sources` or the number of Uptime Kuma monitors.
local BLOCK_PITCHES = {
    hexgauge = { 'air', 'air', 'air' },
    meter = { 'air', 'bar' },
    sparkline = { 'text', 'text' },
    ribbon = { 'text', 'text', 'text' },
    equalizer = { 'text', 'text' },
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
-- to show (no monitors).
local function block_pitches(block_spec)
    local kind = block_spec.kind
    if kind == 'lines' then
        return repeated(block_spec.count, pitch_of(block_spec.pitch or 'text'))
    end
    if kind == 'thermals' then
        return repeated(#block_spec.sources, pitch_of(block_spec.pitch or 'text'))
    end
    if kind == 'heartbeats' then
        return repeated(M.uptime_kuma.rows, pitch_of(block_spec.pitch or 'text'))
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
    if kind == 'lines' or kind == 'thermals' or kind == 'heartbeats' then
        return #block_pitches(block_spec)
    end
    return ({ hexgauge = 3, meter = 1 })[kind] or 0
end

-- Panel structures. Card titles are drawn by hud.lua in the display font; each
-- card is a gap row, a title zone and its blocks; `pitch = 'air'` marks rows
-- with icons or a label above a bar. The clock and calendar are satellites:
-- narrow windows beside the data panels, nearer the middle of the screen.
M.panels = {
    right = {
        name = 'right',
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
                    { kind = 'lines', count = 3 },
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
        cards = {
            {
                title = 'M E M O R Y',
                blocks = {
                    { kind = 'hexgauge', source = 'mem' },
                    { kind = 'meter', source = 'swap' },
                    { kind = 'lines', count = 1, pitch = 'air' },
                    { kind = 'lines', count = 3 },
                },
            },
            {
                title = 'S T O R A G E',
                blocks = {
                    { kind = 'meter', source = 'fs /' },
                    { kind = 'meter', source = 'fs /mnt/storage1' },
                    { kind = 'meter', source = 'fs /mnt/nas' },
                    { kind = 'lines', count = 1, pitch = 'air' },
                    { kind = 'sparkline', source = 'diskio' },
                },
            },
            {
                title = 'N E T W O R K',
                blocks = {
                    { kind = 'lines', count = 2, pitch = 'air' },
                    { kind = 'sparkline', source = 'net' },
                    { kind = 'lines', count = 2, pitch = 'air' },
                },
            },
            {
                title = 'T H E R M A L S',
                blocks = {
                    { kind = 'thermals', pitch = 'air', sources = { 'tctl', 'gpu', 'nvme0', 'nvme1' } },
                },
            },
            { title = 'I N F O', blocks = { { kind = 'lines', count = 3, pitch = 'air' } } },
        },
    },
    clock = {
        name = 'clock',
        width = 260,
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
}

-- Uptime Kuma -----------------------------------------------------------------
-- The MONITORS card has one row per monitor, so its height must be known when
-- the panel is laid out. The public status page lists the monitors; the
-- services table (theme.keys) names the instance and optionally one group to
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

function M.configure(services)
    M.services = services or {}
    M.uptime_kuma.rows = 0
    M.uptime_kuma.monitors = {}
    if M.services.uptime_kuma_url then
        local page_url = M.uptime_kuma_urls(M.services)
        M.uptime_kuma.monitors = M.parse_status_page(shell("curl -s -m 10 '" .. page_url .. "'"),
            M.services.uptime_kuma_group)
        M.uptime_kuma.rows = math.min(#M.uptime_kuma.monitors, M.uptime_kuma.max_rows)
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
        window_width = (spec.width or M.panel_width) + M.window_extra,
        chrome = spec.chrome ~= false,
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
        block.row_tops = { block.y }
        for i = 2, #pitches do
            block.row_tops[i] = block.row_tops[i - 1] + pitches[i - 1]
        end
    end

    if spec.clock then
        local rows = math.ceil(2 * (M.clock.tick_outer + M.clock.pad) / M.line_height)
        local height = rows * M.line_height
        resolved.clock = { y = 0, height = height, center_y = height / 2 }
        add_rows(repeated(rows, M.pitch.text))
    end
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
            -- hex gauge rows start beside the gauge; every row starts at the margin
            local inset = M.margin + (block.kind == 'hexgauge' and M.hexgauge.text_offset or 0)
            for i = 1, block.text_rows do
                put(block.row + i - 1, ('${goto %d}%s'):format(inset, next_line()))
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
        -- conky drops a last line that is empty and unterminated
        return table.concat(out, '\n') .. '\n'
    end

    return builder
end

return M
