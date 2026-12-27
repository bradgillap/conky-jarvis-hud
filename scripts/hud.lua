-- hud.lua — Cairo graphics for the HUD panels, loaded by conky via lua_load.
-- Positions come from layout.lua, colours and fonts from theme.lua, the machine
-- (drives, sensors, network port, thresholds) from config.lua via theme.lua, so
-- nothing here is hard-coded: the panel files place their text on the same rows.
-- Also provides the ${lua_parse} helpers the panel text uses (sensors, GPU
-- readings, history peaks, calendar, week strip, tasks).
--
-- conky 1.22.1 has no conky_surface(); drawing goes through the X11 window.

require 'cairo'
require 'cairo_xlib'

local scripts_directory = debug.getinfo(1, 'S').source:match('^@(.*/)')
local theme = dofile(scripts_directory .. '../theme.lua')
local layout = theme.load('layout.lua')
local config = theme.config
local thresholds = theme.thresholds
layout.configure(theme.keys)

local HISTORY_LENGTH = 60      -- one sample per update; 60 = one minute at 1 s
local GPU_SAMPLE_SECONDS = 4    -- nvidia-smi takes ~40 ms; sample it sparingly
local CORES = 8                 -- threads shown by the equalizer; set below
-- colours -------------------------------------------------------------------

local function rgba(name, alpha)
    local r, g, b = theme.rgb(name)
    return r, g, b, alpha
end

local function set_color(cr, name, alpha)
    cairo_set_source_rgba(cr, rgba(name, alpha))
end

-- readings ------------------------------------------------------------------

local function run(command)
    local pipe = io.popen(command .. ' 2>/dev/null')
    if pipe == nil then return '' end
    local output = pipe:read('*a')
    pipe:close()
    return output
end

local function number(expression)
    return tonumber(conky_parse(expression)) or 0
end

-- Threads shown by the equalizer and the reactor paddles: config.lua may pin
-- them (config.cpu_threads), otherwise the kernel's count.
local threads_setting = tonumber(config.cpu_threads)
CORES = threads_setting or math.max(1, math.floor(tonumber(run('nproc')) or 8))
-- conky prints disk speeds with a unit suffix ("0B", "1.4MiB"): convert to KiB.
local KIB_PER_UNIT = { B = 1 / 1024, k = 1, KiB = 1, M = 1024, MiB = 1024, G = 1024 ^ 2, GiB = 1024 ^ 2 }
local function kib(expression)
    local value, unit = conky_parse(expression):match('([%d%.]+)%s*([%a]*)')
    value = tonumber(value)
    if value == nil then return 0 end
    return value * (KIB_PER_UNIT[unit] or 1)
end

local function kib_string(value)
    if value >= 1024 * 1024 then return ('%.1f GiB/s'):format(value / 1024 ^ 2) end
    if value >= 1024 then return ('%.1f MiB/s'):format(value / 1024) end
    return ('%d KiB/s'):format(math.floor(value))
end

-- One nvidia-smi call feeds every GPU reading; cached between samples.
local GPU_QUERY = 'nvidia-smi --query-gpu=utilization.gpu,power.draw,temperature.gpu,clocks.gr,'
    .. 'memory.used,memory.total,fan.speed,power.limit,utilization.encoder,utilization.decoder,'
    .. 'pcie.link.gen.current,pcie.link.width.current --format=csv,noheader,nounits'
local GPU_FIELDS = {
    'util', 'power', 'temp', 'clock', 'vram_used', 'vram_total', 'fan',
    'power_limit', 'encoder', 'decoder', 'pcie_gen', 'pcie_width',
}
local gpu_readings, gpu_sampled_at, gpu_model

local function gpu(field)
    local now = os.time()
    if gpu_readings == nil or now - gpu_sampled_at >= GPU_SAMPLE_SECONDS then
        gpu_readings = {}
        local index = 0
        for value in run(GPU_QUERY):gmatch('[^,\n]+') do
            index = index + 1
            gpu_readings[GPU_FIELDS[index]] = tonumber(value:match('[%d%.]+')) or 0
        end
        local total = gpu_readings.vram_total
        gpu_readings.vram_percent = total > 0 and math.floor(gpu_readings.vram_used / total * 100) or 0
        gpu_sampled_at = now
    end
    return gpu_readings[field] or 0
end

-- sensors --------------------------------------------------------------------
-- config.lua names sensors; each resolves to a sysfs file read once per update
-- (or to nvidia-smi for 'gpu'):
--   'gpu'             the NVIDIA card's temperature
--   'k10temp'         the first hwmon chip named k10temp, temp1
--   'k10temp/3'       the same chip, temp3
--   'nvme@nvme0'      chip 'nvme' whose device is nvme0 (lsblk's controller
--                     name) — two identical chips differ only by device
-- conky 1.22's ${hwmon} cannot tell identical chips apart, hence the Lua read.

local HWMON = '/sys/class/hwmon/'
local chips, chips_listed_at
-- One popen lists every chip as "<dir>|<name>|<device>": the device is the
-- basename of the chip's sysfs device (nvme0, 0000:00:18.3, 1-0050), which is
-- what tells two identical chips apart.
local function list_chips()
    chips, chips_listed_at = {}, os.time()
    local pipe = io.popen('for d in ' .. HWMON .. 'hwmon*; do n=$(cat "$d/name" 2>/dev/null); '
        .. 'b=$(readlink -f "$d/device" 2>/dev/null); echo "$d|${n:-}|${b##*/}"; done')
    if pipe == nil then return chips end
    for line in pipe:lines() do
        local dir, name, device = line:match('^([^|]+)|([^|]*)|([^|]*)$')
        if dir then
            table.insert(chips, { dir = dir .. '/', name = name, device = device })
        end
    end
    pipe:close()
    return chips
end

-- Splits a sensor spec into chip, input index and optional device name.
local function parse_sensor(spec)
    local chip, device, input = spec:match('^([%w_]+)@([^/]+)/(%d+)$')
    if chip then return chip, tonumber(input), device end
    chip, device = spec:match('^([%w_]+)@([^/]+)$')
    if chip then return chip, 1, device end
    chip, input = spec:match('^([%w_]+)/(%d+)$')
    if chip then return chip, tonumber(input), nil end
    return spec, 1, nil
end

local sensor_files = {}     -- spec -> { file = ... } | { gpu = true } | { retry = time }

local function resolve_sensor(spec)
    local entry = sensor_files[spec]
    if entry and (entry.file or entry.gpu or os.time() < entry.retry) then return entry end
    if spec == 'gpu' then
        sensor_files[spec] = { gpu = true }
        return sensor_files[spec]
    end
    if chips == nil or os.time() - chips_listed_at >= 60 then list_chips() end
    local chip, input, device = parse_sensor(spec)
    for _, c in ipairs(chips) do
        if c.name == chip and (device == nil or c.device == device) then
            sensor_files[spec] = { file = c.dir .. 'temp' .. input .. '_input' }
            return sensor_files[spec]
        end
    end
    io.stderr:write(('hud.lua: sensor %s not found under %s (config.lua sensors; retrying in 60s)\n'):format(spec, HWMON))
    sensor_files[spec] = { retry = os.time() + 60 }
    return sensor_files[spec]
end

-- Degrees (integer) or nil while the sensor is missing.
local function sensor_value(spec)
    local entry = resolve_sensor(spec)
    if entry.gpu then return math.floor(gpu('temp')) end
    if entry.file == nil then return nil end
    local file = io.open(entry.file)
    if file == nil then return nil end
    local raw = file:read('*l')
    file:close()
    local value = tonumber(raw)
    if value == nil then return nil end
    return math.floor(value / 1000)
end

-- Degrees with a colour that follows the reading: theme.temperature() does the
-- same for conky variables evaluated in the panel text.
local function temperature_color(value)
    if value >= thresholds.critical then return 'red' end
    if value >= thresholds.warn then return 'amber' end
    return 'accent'
end

local function temperature_markup(value)
    local color = value >= thresholds.critical and 'color6' or value >= thresholds.warn and 'color4' or 'color'
    return '${' .. color .. '}' .. value .. 'C${color}'
end

-- ${lua_parse sensor k10temp}: coloured degrees ('--' while the sensor is gone)
function conky_sensor(spec)
    local value = sensor_value(spec)
    if value == nil then return '${color2}--${color}' end
    return temperature_markup(value)
end

-- ${lua_parse thermal 2}: the Nth THERMALS row (config.sensors.thermals)
function conky_thermal(index)
    local row = config.sensors.thermals[tonumber(index)]
    if row == nil then return '' end
    return conky_sensor(row.sensor)
end

-- MISSIONS: scripts/tasks.sh (cached for a minute) → layout.tasks. A failed
-- fetch prints nothing and keeps the previous data.
local tasks_sampled_at

local function tasks_refresh()
    local now = os.time()
    if tasks_sampled_at == nil or now - tasks_sampled_at >= 60 then
        tasks_sampled_at = now
        local output = run("'" .. scripts_directory .. "tasks.sh'")
        if output ~= '' then
            layout.tasks.summary, layout.tasks.items = layout.parse_tasks(output)
        end
    end
end

local function tasks_summary()
    tasks_refresh()
    return layout.tasks.summary or {}
end

-- The meter's reading: today's completed share of the tasks due today.
local function tasks_percent()
    local summary = tasks_summary()
    local total = summary.due_total or 0
    if total == 0 then return 0 end
    return math.min(100, (summary.done_today or 0) / total * 100)
end

-- Value sources for gauges, meters and graphs. A source is a list of series
-- (each with a read function and a newest-first history) plus a fixed scale or
-- an autoscale floor.
local sources = {}
local function define(name, spec)
    for _, series in ipairs(spec.series) do
        series.values = {}
    end
    sources[name] = spec
end

local interface = layout.interface()

define('cpu', { scale = 100, series = { { read = function() return number('${cpu cpu0}') end } } })
define('gpu', { scale = 100, series = { { read = function() return gpu('util') end } } })
define('mem', { scale = 100, series = { { read = function() return number('${memperc}') end } } })
define('swap', { scale = 100, series = { { read = function() return number('${swapperc}') end } } })
define('fan', { scale = 100, series = { { read = function() return gpu('fan') end } } })
define('net', {
    floor = 1024,
    series = {
        { read = function() return number('${downspeedf ' .. interface .. '}') end },
        { read = function() return number('${upspeedf ' .. interface .. '}') end },
    },
})
define('diskio', {
    floor = 1024,
    series = {
        { read = function() return kib('${diskio_read}') end },
        { read = function() return kib('${diskio_write}') end },
    },
})
-- Today's completed share of the tasks due today (scripts/tasks.sh).
define('tasks', { scale = 100, series = { { read = function() return tasks_percent() end } } })

local function source(name)
    local spec = sources[name]
    if spec == nil and name:sub(1, 3) == 'fs ' then
        local path = name:sub(4)
        -- An unmounted path (offline NAS) is never polled: conky would log a
        -- statfs error on every update. The meter shows empty instead.
        local mounted = '${if_mounted ' .. path .. '}1${else}0${endif}'
        spec = { scale = 100, series = { { read = function()
            if conky_parse(mounted) ~= '1' then return 0 end
            return number('${fs_used_perc ' .. path .. '}')
        end } } }
        define(name, spec)
    end
    if spec == nil then
        error('unknown source ' .. name)
    end
    -- a plain return: assert() would pass its message on as a second value
    return spec
end

local function sample(spec)
    for _, series in ipairs(spec.series) do
        table.insert(series.values, 1, series.read())
        if #series.values > HISTORY_LENGTH then
            series.values[#series.values] = nil
        end
    end
end

local function latest(spec)
    return spec.series[1].values[1] or 0
end

local function scale_of(spec)
    if spec.scale then return spec.scale end
    local peak = spec.floor or 1
    for _, series in ipairs(spec.series) do
        for _, value in ipairs(series.values) do
            if value > peak then peak = value end
        end
    end
    return peak
end

local function peak_of(spec)
    local peak = 0
    for _, value in ipairs(spec.series[1].values) do
        if value > peak then peak = value end
    end
    return peak
end

-- ${lua_parse} helpers for the panel text ------------------------------------

function conky_gpu(field)
    if field == 'model' then
        gpu_model = gpu_model or run('nvidia-smi --query-gpu=name --format=csv,noheader'):gsub('%s+$', '')
        return gpu_model
    end
    return ('%d'):format(math.floor(gpu(field)))
end

function conky_peak(name)
    local spec = source(name)
    local peak = peak_of(spec)
    if spec.scale then return ('%d%%'):format(peak) end
    return kib_string(peak)
end

-- lua_parse output is parsed again by conky, so colours are returned as markup
-- (colour bytes from conky_parse would be mangled when text follows them).
local function highlight(text)
    return '${color4}' .. text .. '${color}'
end

local function calendar_rows()
    local now = os.date('*t')
    local first = os.time({ year = now.year, month = now.month, day = 1, hour = 12 })
    local next_month = os.time({ year = now.year, month = now.month + 1, day = 1, hour = 12 })
    local start_column = tonumber(os.date('%u', first)) - 1
    local days = os.date('*t', next_month - 86400).day
    local rows = {}
    local row = {}
    for _ = 1, start_column do table.insert(row, '  ') end
    for day = 1, days do
        local cell = ('%2d'):format(day)
        table.insert(row, day == now.day and highlight(cell) or cell)
        if #row == 7 then
            table.insert(rows, table.concat(row, ' '))
            row = {}
        end
    end
    if #row > 0 then
        while #row < 7 do table.insert(row, '  ') end
        table.insert(rows, table.concat(row, ' '))
    end
    return rows
end

-- WEEK sits at a fixed column: alignr/alignc leak into following lines. The
-- calendar panel is layout.panels.calendar's width; "WEEK 52" is 67 px wide.
function conky_cal_header()
    local right_edge = layout.panels.calendar.width + layout.window_extra - 9
    local column = right_edge - 67
    return ('%s %d${goto %d}${color2}WEEK %s${color}'):format(os.date('%B'):upper(), os.date('%Y'), column, os.date('%V'))
end

function conky_cal_row(index)
    return calendar_rows()[tonumber(index) + 1] or ''
end

-- Uptime Kuma: the public status page, polled once a minute (the server caches
-- it too). Rows follow layout.uptime_kuma.monitors so text and strips align.
local uptime_monitors, uptime_sampled_at

local function fetch_uptime_kuma(services)
    local page_url, heartbeat_url = layout.uptime_kuma_urls(services)
    local beats = run("curl -s -m 10 '" .. heartbeat_url .. "'")
    local beat_lists = beats:match('"heartbeatList":(%b{})')
    if beat_lists == nil then
        return nil
    end
    local page = run("curl -s -m 10 '" .. page_url .. "'")
    local monitors = {}
    for index, monitor in ipairs(layout.parse_status_page(page, services.uptime_kuma_group)) do
        if index > layout.uptime_kuma.max_rows then break end
        local monitor_beats = beat_lists:match('"' .. monitor.id .. '":(%b[])') or ''
        local statuses = {}
        for status in monitor_beats:gmatch('"status":(%d+)') do
            table.insert(statuses, status)
        end
        table.insert(monitors, {
            name = monitor.name,
            beats = statuses,
            uptime = tonumber(beats:match('"' .. monitor.id .. '_24":([%d%.]+)')) or 0,
        })
    end
    return monitors
end

-- Polls once a minute; a failed fetch keeps the previous data.
local function uptime_kuma()
    local now = os.time()
    if uptime_monitors == nil or now - uptime_sampled_at >= 60 then
        uptime_sampled_at = now
        local monitors = fetch_uptime_kuma(theme.keys)
        if monitors then
            uptime_monitors = monitors
        elseif uptime_monitors == nil then
            uptime_monitors = {}
        end
    end
    return uptime_monitors
end

-- ${lua_parse monitor field|row}: "name|1" or "uptime|1" (rows are 1-based).
function conky_monitor(argument)
    local field, index = argument:match('^(%a+)|(%d+)$')
    local monitor = uptime_kuma()[tonumber(index)]
    if monitor == nil then return '' end
    if field == 'name' then return monitor.name:sub(1, 11) end
    if field == 'uptime' then
        local percent = monitor.uptime * 100
        local color = percent >= 99.9 and 'color1' or percent >= 90 and 'color4' or 'color6'
        return '${' .. color .. '}' .. ('%.1f%%'):format(percent) .. '${color}'
    end
    return ''
end

-- Degrees with a colour that follows the reading. Done in Lua because conky
-- evaluates if_match before lua_parse runs.
function conky_gpu_temperature()
    return conky_sensor('gpu')
end

-- Cuts a UTF-8 string to at most `limit` characters, adding an ellipsis.
local function utf8_cut(text, limit)
    local chars = 0
    for i = 1, #text do
        local byte = text:byte(i)
        if byte < 0x80 or byte >= 0xC0 then
            chars = chars + 1
            if chars > limit then return text:sub(1, i - 1) .. '\u{2026}' end
        end
    end
    return text
end

-- Task rows: the title column runs from the inset (x 32) to the due column at
-- x 218 — 19 characters at 9.6 px.
local TASK_TITLE_CHARS = 19
local TASK_DUE_COLUMN = 218

local function task_due_text(item)
    local now = os.time()
    if item.state == 'late' then
        local days = math.floor((now - item.due) / 86400)
        if days < 1 then return '${color6}' .. os.date('%H:%M', item.due) .. '${color}' end
        return '${color6}-' .. days .. 'D${color}'
    end
    if item.state == 'today' then
        return '${color4}' .. os.date('%H:%M', item.due) .. '${color}'
    end
    if item.state == 'soon' then
        return '${color2}+' .. math.max(1, math.ceil((item.due - now) / 86400)) .. 'D${color}'
    end
    return ''
end

-- ${lua_parse tasks summary} — the card's header row.
function conky_tasks(field)
    if field ~= 'summary' then return '' end
    local s = tasks_summary()
    local open, due, late = s.open or 0, s.due_today or 0, s.late or 0
    if open == 0 then
        return theme.muted('ALL CLEAR') .. '${color1}NO OPEN MISSIONS${color}'
    end
    local due_color = due > 0 and 'color4' or 'color1'
    local late_color = late > 0 and 'color6' or 'color2'
    return theme.muted('OPEN') .. '${color1}' .. open .. '${color}   '
        .. theme.muted('DUE') .. '${' .. due_color .. '}' .. due .. '${color}   '
        .. theme.muted('LATE') .. '${' .. late_color .. '}' .. late .. '${color}'
end

-- ${lua_parse task title|2} / ${lua_parse task due|2}: one MISSIONS row.
function conky_task(argument)
    local field, index = argument:match('^(%a+)|(%d+)$')
    if field == nil then return '' end
    local item = layout.tasks.items[tonumber(index)]
    if item == nil then return '' end
    if field == 'title' then
        -- lua_parse output is parsed again by conky: no $ in titles
        return utf8_cut(item.title:gsub('%$', ''), TASK_TITLE_CHARS)
    end
    if field == 'due' then
        return task_due_text(item)
    end
    return ''
end

-- The meter label under the task rows.
function conky_tasks_meter()
    local s = tasks_summary()
    local total, done = s.due_total or 0, s.done_today or 0
    if total == 0 then
        return theme.icon(0xF046A) .. theme.muted('TODAY') .. '${color2}NOTHING DUE${color}'
    end
    return theme.icon(0xF046A) .. theme.muted('TODAY') .. ('${color1}%d${color} / %d DONE'):format(done, total)
end

-- Pending apt upgrades, counted hourly from a simulation (no root needed).
-- Exposed through lua_parse because text after an execi on the same line is
-- not laid out correctly by conky 1.22.
local updates_count, updates_sampled_at

function conky_updates()
    local now = os.time()
    if updates_count == nil or now - updates_sampled_at >= 3600 then
        updates_sampled_at = now
        updates_count = 0
        for line in run('apt-get -s upgrade'):gmatch('[^\n]+') do
            if line:match('^Inst ') then
                updates_count = updates_count + 1
            end
        end
    end
    return ('%d packages'):format(updates_count)
end

-- cairo primitives ----------------------------------------------------------

local function stroke(cr, width, color, alpha)
    cairo_set_line_width(cr, width)
    set_color(cr, color, alpha)
    cairo_stroke(cr)
end

local function hexagon_path(cr, cx, cy, r)
    cairo_move_to(cr, cx, cy - r)
    for i = 1, 5 do
        local angle = -math.pi / 2 + i * math.pi / 3
        cairo_line_to(cr, cx + r * math.cos(angle), cy + r * math.sin(angle))
    end
    cairo_close_path(cr)
end

local function chamfered_rect_path(cr, x, y, w, h, chamfer)
    cairo_move_to(cr, x, y)
    cairo_line_to(cr, x + w - chamfer, y)
    cairo_line_to(cr, x + w, y + chamfer)
    cairo_line_to(cr, x + w, y + h)
    cairo_line_to(cr, x + chamfer, y + h)
    cairo_line_to(cr, x, y + h - chamfer)
    cairo_close_path(cr)
end

-- Clock-wise arc starting at 12 o'clock, from one fraction to another.
local function arc(cr, cx, cy, r, from, to)
    cairo_arc(cr, cx, cy, r, -math.pi / 2 + from * 2 * math.pi, -math.pi / 2 + to * 2 * math.pi)
end

-- Annular sector between two radii, from angle a0 to a1 (radians).
local function sector_path(cr, cx, cy, inner, outer, a0, a1)
    cairo_arc(cr, cx, cy, outer, a0, a1)
    cairo_arc_negative(cr, cx, cy, inner, a1, a0)
    cairo_close_path(cr)
end

-- Text in the display font. cairo_show_text draws from a baseline origin, so
-- the origin is placed to centre the glyph box vertically on center_y and
-- either centre it on cx or start it at x.
local function select_display_font(cr, size)
    cairo_select_font_face(cr, theme.fonts.display, CAIRO_FONT_SLANT_NORMAL, CAIRO_FONT_WEIGHT_BOLD)
    cairo_set_font_size(cr, size)
end

local function text_extents(cr, text)
    local extents = cairo_text_extents_t:create()
    cairo_text_extents(cr, text, extents)
    return extents
end

local function show_text(cr, text, left, center_y, color, alpha)
    local extents = text_extents(cr, text)
    cairo_move_to(cr, left - extents.x_bearing, center_y - extents.y_bearing - extents.height / 2)
    set_color(cr, color, alpha)
    cairo_show_text(cr, text)
end

local function text_centered(cr, text, cx, cy, size, color, alpha)
    select_display_font(cr, size)
    show_text(cr, text, cx - text_extents(cr, text).x_advance / 2, cy, color, alpha)
end

local function text_left(cr, text, x, cy, size, color, alpha)
    select_display_font(cr, size)
    show_text(cr, text, x, cy, color, alpha)
end

local function level_color(value)
    if value >= thresholds.critical_percent then return 'red' end
    if value >= thresholds.warn_percent then return 'amber' end
    return 'accent'
end

-- widgets -------------------------------------------------------------------

local function draw_honeycomb(cr, width, height)
    local r = 12
    local dx, dy = r * math.sqrt(3), r * 1.5
    for row = 0, height / dy do
        local shift = row % 2 == 1 and dx / 2 or 0
        for col = -1, width / dx do
            hexagon_path(cr, col * dx + shift, row * dy, r - 1)
        end
    end
    stroke(cr, 1, 'accent', 0.05)
end

local function draw_brackets(cr, width, height)
    local length = 22
    cairo_move_to(cr, 0, length)
    cairo_line_to(cr, 0, 0)
    cairo_line_to(cr, length, 0)
    cairo_move_to(cr, width - 1, height - length)
    cairo_line_to(cr, width - 1, height - 1)
    cairo_line_to(cr, width - 1 - length, height - 1)
    stroke(cr, 1, 'accent', 0.6)
end

local function draw_card(cr, card)
    chamfered_rect_path(cr, card.x, card.y, card.width, card.height, 12)
    cairo_set_source_rgba(cr, 0, 0, 0, 0.28)
    cairo_fill_preserve(cr)
    stroke(cr, 1, 'accent', 0.45)
    -- title in the display font, a bullet to its left, an underline below
    text_left(cr, card.title, layout.margin + layout.title_inset, card.title_center,
        theme.display_font_size, 'accent', 1)
    cairo_rectangle(cr, layout.margin, card.title_center - 3, 6, 6)
    set_color(cr, 'accent', 0.9)
    cairo_fill(cr)
    local y = card.y + layout.title_underline
    cairo_move_to(cr, card.x + 6, y)
    cairo_line_to(cr, card.x + card.width - 6, y)
    stroke(cr, 1, 'accent', 0.3)
    for _, x in ipairs({ card.x + 6, card.x + card.width - 6 }) do
        cairo_arc(cr, x, y, 2, 0, 2 * math.pi)
        set_color(cr, 'accent', 0.7)
        cairo_fill(cr)
    end
end

-- Twelve-hour dial: the hour hand walks a 12-hour circle and the digits show
-- h:mm with AM/PM beside them (Lua's os.date rejects glibc's %-I flag, so the
-- leading zero is dropped here).
local function draw_clock(cr, block, width)
    local clock = layout.clock
    local cx, cy = width / 2, block.center_y
    local now = os.date('*t')

    local glow = cairo_pattern_create_radial(cx, cy, 0, cx, cy, clock.hour_radius + clock.glow_pad)
    cairo_pattern_add_color_stop_rgba(glow, 0, rgba('accent', 0.16))
    cairo_pattern_add_color_stop_rgba(glow, 1, rgba('accent', 0))
    cairo_set_source(cr, glow)
    cairo_arc(cr, cx, cy, clock.hour_radius + 24, 0, 2 * math.pi)
    cairo_fill(cr)
    cairo_pattern_destroy(glow)

    -- second ticks: dim track, then the elapsed ones lit
    local function ticks(lit_upto, color, alpha)
        for i = 0, 59 do
            if i <= lit_upto then
                local angle = i / 60 * 2 * math.pi - math.pi / 2
                local inner = clock.tick_inner - (i % 5 == 0 and 6 or 0)
                cairo_move_to(cr, cx + inner * math.cos(angle), cy + inner * math.sin(angle))
                cairo_line_to(cr, cx + clock.outer * math.cos(angle), cy + clock.outer * math.sin(angle))
            end
        end
        stroke(cr, 2, color, alpha)
    end
    ticks(59, 'accent', 0.25)
    ticks(now.sec, 'accent', 0.95)

    cairo_set_line_cap(cr, CAIRO_LINE_CAP_ROUND)
    arc(cr, cx, cy, clock.minute_radius, 0, 1)
    stroke(cr, 7, 'accent', 0.22)
    arc(cr, cx, cy, clock.minute_radius, 0, (now.min * 60 + now.sec) / 3600)
    stroke(cr, 7, 'accent', 0.95)
    arc(cr, cx, cy, clock.hour_radius, 0, 1)
    stroke(cr, 7, 'accent', 0.22)
    arc(cr, cx, cy, clock.hour_radius, 0, ((now.hour % 12) * 3600 + now.min * 60 + now.sec) / 43200)
    stroke(cr, 7, 'amber', 0.95)
    cairo_set_line_cap(cr, CAIRO_LINE_CAP_BUTT)

    local hour12 = now.hour % 12
    if hour12 == 0 then hour12 = 12 end
    local time = ('%d:%02d'):format(hour12, now.min)
    text_centered(cr, time, cx, cy + clock.time_offset, clock.time_size, 'text', 1)
    select_display_font(cr, clock.time_size)
    local right = cx + text_extents(cr, time).x_advance / 2
    text_left(cr, os.date('%p'), right + 8 * clock.size, cy + clock.time_offset, clock.seconds_size, 'muted', 1)
    text_centered(cr, ('%02d'):format(now.sec), cx, cy + clock.seconds_offset, clock.seconds_size, 'muted', 1)
    text_centered(cr, os.date('%a %d %b %Y'):upper(), cx, cy + clock.date_offset, clock.date_size, 'muted', 1)
end

-- Arc reactor: the machine's heart. A glowing core that shows the CPU load and
-- pulses faster under load; ten paddles around it, each lit by its share of
-- the threads, the whole ring turning faster under load; three progress arcs
-- (CPU cyan, GPU amber, RAM grey); an outer tick ring lit by memory with a
-- slow amber sweep. Geometry from layout.reactor.
local function draw_reactor(cr, block, width)
    local r = layout.reactor
    local cx, cy = width / 2, block.center_y
    local cpu = latest(source('cpu'))
    local gpu_load = latest(source('gpu'))
    local mem = latest(source('mem'))
    local seconds = os.time()
    local load = cpu / 100

    -- core glow: brighter and pulsing faster with load
    local pulse = 0.5 + 0.5 * math.sin(seconds * (2 + 6 * load))
    local glow = cairo_pattern_create_radial(cx, cy, 0, cx, cy, r.core + r.glow_pad)
    cairo_pattern_add_color_stop_rgba(glow, 0, rgba('accent', 0.40 + 0.35 * load + 0.15 * pulse))
    cairo_pattern_add_color_stop_rgba(glow, 0.45, rgba('accent', 0.14 + 0.25 * load))
    cairo_pattern_add_color_stop_rgba(glow, 1, rgba('accent', 0))
    cairo_set_source(cr, glow)
    cairo_arc(cr, cx, cy, r.core + 40, 0, 2 * math.pi)
    cairo_fill(cr)
    cairo_pattern_destroy(glow)

    -- paddles: annular sectors between inner and outer radius, rotating
    local count = r.paddles
    local span = 2 * math.pi / count
    local gap = span * 0.24
    local rotation = seconds * (4 + 24 * load) * math.pi / 180
    local per = math.max(1, math.ceil(CORES / count))
    for i = 0, count - 1 do
        local a0 = rotation + i * span + gap / 2
        local a1 = rotation + (i + 1) * span - gap / 2
        local group = 0
        for t = 1, per do
            group = group + number('${cpu cpu' .. math.min(CORES, i * per + t) .. '}')
        end
        group = group / per
        sector_path(cr, cx, cy, r.paddle_inner, r.paddle_outer, a0, a1)
        set_color(cr, level_color(group), 0.18 + 0.75 * group / 100)
        cairo_fill_preserve(cr)
        stroke(cr, 1.2, 'accent', 0.55)
    end

    -- progress arcs
    cairo_set_line_cap(cr, CAIRO_LINE_CAP_ROUND)
    local rings = {
        { value = cpu, radius = r.rings[1], color = 'accent' },
        { value = gpu_load, radius = r.rings[2], color = 'amber' },
        { value = mem, radius = r.rings[3], color = 'muted' },
    }
    for _, ring in ipairs(rings) do
        arc(cr, cx, cy, ring.radius, 0, 1)
        stroke(cr, 3, ring.color, 0.3)
        arc(cr, cx, cy, ring.radius, 0, math.max(0.002, ring.value / 100))
        stroke(cr, 3, ring.color, 0.9)
    end
    cairo_set_line_cap(cr, CAIRO_LINE_CAP_BUTT)

    -- outer tick ring: lit by memory; a slow amber sweep passes over it
    local sweep = (seconds % 24) / 24 * 2 * math.pi
    for i = 0, 59 do
        local angle = i / 60 * 2 * math.pi - math.pi / 2
        local inner = r.tick_inner - (i % 5 == 0 and 6 or 0)
        cairo_move_to(cr, cx + inner * math.cos(angle), cy + inner * math.sin(angle))
        cairo_line_to(cr, cx + r.outer * math.cos(angle), cy + r.outer * math.sin(angle))
        if i <= mem / 100 * 60 then
            stroke(cr, 2, 'accent', 0.9)
        else
            stroke(cr, 2, 'accent', 0.35)
        end
        local difference = math.atan(math.sin(angle - sweep), math.cos(angle - sweep))
        if math.abs(difference) < 0.22 then
            cairo_move_to(cr, cx + (inner - 2) * math.cos(angle), cy + (inner - 2) * math.sin(angle))
            cairo_line_to(cr, cx + r.outer * math.cos(angle), cy + r.outer * math.sin(angle))
            stroke(cr, 2, 'amber', 0.95)
        end
    end

    -- core disc and reading
    cairo_arc(cr, cx, cy, r.core, 0, 2 * math.pi)
    set_color(cr, 'accent', 0.10)
    cairo_fill_preserve(cr)
    stroke(cr, 2, 'accent', 0.85)
    cairo_arc(cr, cx, cy, r.core - r.core_inset, 0, 2 * math.pi)
    stroke(cr, 1, 'accent', 0.45)
    text_centered(cr, ('%d'):format(cpu), cx, cy + r.value_offset, r.value_size, 'text', 1)
    text_centered(cr, 'CPU', cx, cy + r.label_offset, 8 * r.size, 'muted', 1)
    text_centered(cr, 'A R C   R E A C T O R', cx, block.caption_y, r.caption_size, 'accent', 0.9)
end

local function draw_hexgauge(cr, block, value)
    local cx, cy = layout.hexgauge.center_x, block.y + block.height / 2
    local r = layout.hexgauge.radius
    hexagon_path(cr, cx, cy, r)
    set_color(cr, 'accent', 0.07)
    cairo_fill_preserve(cr)
    stroke(cr, 5, 'accent', 0.3)

    -- progress walks the perimeter from the top vertex, clock-wise
    local vertices = {}
    for i = 0, 6 do
        local angle = -math.pi / 2 + i * math.pi / 3
        vertices[i] = { x = cx + r * math.cos(angle), y = cy + r * math.sin(angle) }
    end
    local remaining = value / 100 * 6 * r
    cairo_move_to(cr, vertices[0].x, vertices[0].y)
    for i = 1, 6 do
        local a, b = vertices[i - 1], vertices[i]
        if remaining >= r then
            cairo_line_to(cr, b.x, b.y)
            remaining = remaining - r
        else
            local f = remaining / r
            cairo_line_to(cr, a.x + (b.x - a.x) * f, a.y + (b.y - a.y) * f)
            break
        end
    end
    cairo_set_line_cap(cr, CAIRO_LINE_CAP_ROUND)
    stroke(cr, 5, level_color(value), 0.95)
    cairo_set_line_cap(cr, CAIRO_LINE_CAP_BUTT)

    text_centered(cr, ('%d'):format(value), cx, cy - 4, 20, 'text', 1)
    text_centered(cr, 'PCT', cx, cy + 13, 8, 'muted', 1)
end

local function draw_blocks(cr, x, y, spec, value, color)
    local filled = math.floor(value / 100 * spec.blocks + 0.5)
    for i = 0, spec.blocks - 1 do
        cairo_rectangle(cr, x + i * (spec.block_width + spec.gap), y, spec.block_width, spec.height)
        if i < filled then
            set_color(cr, color, 0.95)
        else
            set_color(cr, 'track', 0.8)
        end
        cairo_fill(cr)
    end
end

local function draw_meter(cr, block, value)
    local spec = layout.meter
    draw_blocks(cr, block.x, block.row_tops[2] + spec.top, spec, value, level_color(value))
end

-- One heartbeat strip per monitor row: the most recent checks as blocks.
local function draw_heartbeats(cr, block)
    local spec = layout.row_bar
    for index, monitor in ipairs(uptime_kuma()) do
        local y = block.row_tops[index] + (block.pitches[index] - spec.height) / 2
        local count = #monitor.beats
        for slot = 0, spec.blocks - 1 do
            local status = monitor.beats[count - (spec.blocks - 1 - slot)]
            cairo_rectangle(cr, spec.x + slot * (spec.block_width + spec.gap), y, spec.block_width, spec.height)
            if status == '1' then
                set_color(cr, 'accent', 0.95)
            elseif status == '0' then
                set_color(cr, 'red', 0.95)
            else
                set_color(cr, 'muted', 0.25)
            end
            cairo_fill(cr)
        end
    end
end

-- One mini bar per configured sensor row; a missing sensor draws an empty track.
local function draw_thermals(cr, block)
    local spec = layout.row_bar
    for i, name in ipairs(block.sources) do
        local y = block.row_tops[i] + (block.pitches[i] - spec.height) / 2
        local temperature = sensor_value(name)
        local percent = temperature and math.max(0, math.min(100, (temperature - 20) / 70 * 100)) or 0
        local color = temperature and temperature_color(temperature) or 'accent'
        draw_blocks(cr, spec.x, y, spec, percent, color)
    end
end

-- One priority bullet per MISSIONS row, drawn in the inset the rows leave.
local function draw_tasks(cr, block)
    tasks_refresh()
    for i, item in ipairs(layout.tasks.items) do
        if i > #block.row_tops then break end
        local cy = block.row_tops[i] + block.pitches[i] / 2
        local cx = layout.margin + 6
        local priority = item.priority or 0
        hexagon_path(cr, cx, cy, 5)
        if priority >= 4 then
            set_color(cr, 'red', 0.95)
            cairo_fill(cr)
        elseif priority == 3 then
            set_color(cr, 'amber', 0.95)
            cairo_fill(cr)
        elseif priority == 2 then
            set_color(cr, 'accent', 0.95)
            cairo_fill(cr)
        elseif priority == 1 then
            set_color(cr, 'muted', 0.9)
            cairo_fill(cr)
        else
            set_color(cr, 'track', 0.9)
            cairo_fill_preserve(cr)
            stroke(cr, 1, 'muted', 0.6)
        end
    end
end

local function draw_sparkline(cr, block, spec)
    local top, bottom = block.y + 10, block.y + block.height - 5
    local scale = scale_of(spec)
    cairo_move_to(cr, block.x, bottom)
    cairo_line_to(cr, block.x + block.width, bottom)
    stroke(cr, 1, 'track', 0.6)

    for index, series in ipairs(spec.series) do
        local values = series.values
        local count = #values
        if count >= 2 then
            -- newest sample on the right edge, older ones to the left
            local function point(i)
                local x = block.x + (count - i) / (HISTORY_LENGTH - 1) * block.width
                return x, bottom - values[i] / scale * (bottom - top)
            end
            local color = index == 1 and 'accent' or 'amber'
            if index == 1 then
                local fill = cairo_pattern_create_linear(0, top, 0, bottom)
                cairo_pattern_add_color_stop_rgba(fill, 0, rgba(color, 0.35))
                cairo_pattern_add_color_stop_rgba(fill, 1, rgba(color, 0.02))
                cairo_move_to(cr, block.x, bottom)
                for i = #values, 1, -1 do
                    local x, y = point(i)
                    cairo_line_to(cr, x, y)
                end
                cairo_line_to(cr, select(1, point(1)), bottom)
                cairo_close_path(cr)
                cairo_set_source(cr, fill)
                cairo_fill(cr)
                cairo_pattern_destroy(fill)
            end
            cairo_move_to(cr, point(#values))
            for i = #values - 1, 1, -1 do
                local x, y = point(i)
                cairo_line_to(cr, x, y)
            end
            stroke(cr, 1.5, color, 0.95)
            local x, y = point(1)
            cairo_arc(cr, x, y, 2.5, 0, 2 * math.pi)
            set_color(cr, color, 1)
            cairo_fill(cr)
        end
    end
end

-- Tilted history graph: the series is extruded back-right to read as 3D.
local function draw_ribbon(cr, block, spec)
    local dx, dy = 18, 14
    local front_x, width = block.x, block.width - dx
    local top, base = block.y + 8, block.y + block.height - 20
    local scale = scale_of(spec)
    local values = spec.series[1].values
    local count = #values
    local function point(i)
        return front_x + (count - i) / (HISTORY_LENGTH - 1) * width, base - values[i] / scale * (base - top)
    end

    -- floor plane
    cairo_move_to(cr, front_x, base)
    cairo_line_to(cr, front_x + width, base)
    cairo_line_to(cr, front_x + width + dx, base + dy)
    cairo_line_to(cr, front_x + dx, base + dy)
    cairo_close_path(cr)
    set_color(cr, 'track', 0.3)
    cairo_fill_preserve(cr)
    stroke(cr, 1, 'track', 0.9)

    if #values >= 2 then
        -- back top edge, top surface, front face, end cap
        cairo_move_to(cr, select(1, point(#values)) + dx, select(2, point(#values)) + dy)
        for i = #values - 1, 1, -1 do
            local x, y = point(i)
            cairo_line_to(cr, x + dx, y + dy)
        end
        stroke(cr, 1, 'accent', 0.5)

        cairo_move_to(cr, point(1))
        for i = 2, #values do
            cairo_line_to(cr, point(i))
        end
        for i = #values, 1, -1 do
            local x, y = point(i)
            cairo_line_to(cr, x + dx, y + dy)
        end
        cairo_close_path(cr)
        set_color(cr, 'accent', 0.18)
        cairo_fill(cr)

        local fill = cairo_pattern_create_linear(0, top, 0, base)
        cairo_pattern_add_color_stop_rgba(fill, 0, rgba('accent', 0.4))
        cairo_pattern_add_color_stop_rgba(fill, 1, rgba('accent', 0.05))
        cairo_move_to(cr, front_x, base)
        for i = #values, 1, -1 do
            cairo_line_to(cr, point(i))
        end
        cairo_line_to(cr, select(1, point(1)), base)
        cairo_close_path(cr)
        cairo_set_source(cr, fill)
        cairo_fill(cr)
        cairo_pattern_destroy(fill)

        local x, y = point(1)
        cairo_move_to(cr, x, base)
        cairo_line_to(cr, x, y)
        cairo_line_to(cr, x + dx, y + dy)
        cairo_line_to(cr, x + dx, base + dy)
        cairo_close_path(cr)
        set_color(cr, 'accent', 0.35)
        cairo_fill(cr)

        cairo_move_to(cr, point(1))
        for i = 2, #values do
            cairo_line_to(cr, point(i))
        end
        stroke(cr, 1.5, 'accent', 1)

        -- peak marker
        local peak_y = base - peak_of(spec) / scale * (base - top)
        cairo_set_dash(cr, { 4, 3 }, 2)
        cairo_move_to(cr, front_x, peak_y)
        cairo_line_to(cr, front_x + width, peak_y)
        stroke(cr, 1, 'amber', 0.7)
        cairo_set_dash(cr, {}, 0)
    end
end

local function draw_equalizer(cr, block)
    local pitch = block.width / CORES
    local base = block.y + block.height - 6
    local max_height = block.height - 12
    for core = 1, CORES do
        local value = number('${cpu cpu' .. core .. '}')
        local x = block.x + (core - 1) * pitch
        cairo_rectangle(cr, x + 1, base - max_height, pitch - 4, max_height)
        set_color(cr, 'track', 0.8)
        cairo_fill(cr)
        cairo_rectangle(cr, x + 1, base - value / 100 * max_height, pitch - 4, value / 100 * max_height)
        set_color(cr, level_color(value), 0.95)
        cairo_fill(cr)
    end
end

local function draw_block(cr, block)
    if block.kind == 'hexgauge' then
        draw_hexgauge(cr, block, latest(source(block.source)))
    elseif block.kind == 'meter' then
        draw_meter(cr, block, latest(source(block.source)))
    elseif block.kind == 'thermals' then
        draw_thermals(cr, block)
    elseif block.kind == 'heartbeats' then
        draw_heartbeats(cr, block)
    elseif block.kind == 'tasks' then
        draw_tasks(cr, block)
    elseif block.kind == 'sparkline' then
        draw_sparkline(cr, block, source(block.source))
    elseif block.kind == 'ribbon' then
        draw_ribbon(cr, block, source(block.source))
    elseif block.kind == 'equalizer' then
        draw_equalizer(cr, block)
    end
end

-- hooks ---------------------------------------------------------------------

-- The sources a panel's Lua state must sample every update: one per block
-- that names a source, plus the panel's own list (the reactor dial reads
-- histories without having a block that names them).
local function used_sources(resolved)
    local list, seen = {}, {}
    local function add(name)
        if name and not seen[name] then
            seen[name] = true
            table.insert(list, source(name))
        end
    end
    for _, name in ipairs(resolved.sources or {}) do add(name) end
    for _, card in ipairs(resolved.cards) do
        for _, block in ipairs(card.blocks) do
            add(block.source)
        end
    end
    return list
end

local panels = {}
for name, spec in pairs(layout.panels) do
    panels[name] = layout.resolve(spec)
    panels[name].sources = used_sources(panels[name])
end
local last_update

-- The window must be exactly as tall as layout.lua predicted; otherwise the
-- row pitches in layout.lua no longer match the font (see scripts/measure-rows.sh).
local height_warned = {}

local function check_height(name, height, expected)
    if height == expected or height_warned[name] then return end
    height_warned[name] = true
    io.stderr:write(('conky: hud: %s panel window is %d px tall, layout.lua expects %d — run scripts/measure-rows.sh\n')
        :format(name, height, expected))
end

local function draw(name)
    local panel = panels[name]
    if conky_window == nil then return end
    local updates = tonumber(conky_parse('${updates}')) or 0
    local width, height = conky_window.width or 0, conky_window.height or 0
    -- the window is created on the first update; wait for it
    if updates < 1 or width < panel.window_width - 2 then return end
    check_height(name, height, panel.height)

    local surface = cairo_xlib_surface_create(conky_window.display, conky_window.drawable,
        conky_window.visual, width, height)
    local cr = cairo_create(surface)

    if updates ~= last_update then
        last_update = updates
        for _, spec in ipairs(panel.sources) do sample(spec) end
    end

    -- chrome stops where the drawing ends: the window is taller than that
    if panel.chrome then
        draw_honeycomb(cr, width, panel.drawn_height)
    end
    if panel.clock then draw_clock(cr, panel.clock, width) end
    if panel.reactor then draw_reactor(cr, panel.reactor, width) end
    for _, card in ipairs(panel.cards) do
        draw_card(cr, card)
        for _, block in ipairs(card.blocks) do
            draw_block(cr, block)
        end
    end
    if panel.chrome then
        draw_brackets(cr, width, panel.drawn_height)
    end

    cairo_destroy(cr)
    cairo_surface_destroy(surface)
end

-- one hook per panel file, named by layout.panel('<name>')
function conky_right()
    draw('right')
end

function conky_left()
    draw('left')
end

function conky_clock()
    draw('clock')
end

function conky_calendar()
    draw('calendar')
end

function conky_reactor()
    draw('reactor')
end

function conky_missions()
    draw('missions')
end
