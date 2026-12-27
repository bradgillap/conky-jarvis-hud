-- keys.example.lua — template for keys.lua. API keys are secrets: never put them
-- in a panel file or in version control. Enable a service by copying this file:
--     cp keys.example.lua keys.lua      (make setup does this for you)
-- filling in the values, and restarting conky (make stop && make run).
-- Values are Lua: quote strings; nil (unquoted) means "not configured".
return {
    -- OpenWeather "Current Weather" API (free tier). Create a key at
    -- https://openweathermap.org/api (Home -> API keys). When both values are
    -- set, the INFO card in conky-left.conf shows OpenWeather instead of wttr.in.
    openweather_key = nil,      -- 32-character API key
    openweather_city_id = nil,  -- numeric id from https://openweathermap.org/find

    -- Uptime Kuma: the right panel gets a MONITORS card with one row per
    -- monitor of the public status page: name, 24h uptime and a heartbeat
    -- strip of the recent checks. Only the URL is required.
    uptime_kuma_url = nil,      -- base URL, e.g. 'https://status.example.com'
    uptime_kuma_slug = nil,     -- status page slug (default 'public')
    uptime_kuma_group = nil,    -- show only this group's monitors (default: all, max 7)
    uptime_kuma_key = nil,      -- Settings -> API Keys; not needed for the public page

    -- Vikunja: the MISSIONS satellite (conky-missions.conf) lists open tasks,
    -- soonest due first, with a priority bullet and a meter of today's
    -- completions. Token: Vikunja Settings -> API Tokens (read access is
    -- enough). Without both values the card hides itself.
    vikunja_url = nil,          -- base URL, e.g. 'https://vikunja.example.com'
    vikunja_token = nil,        -- 'tk_...' API token
}
