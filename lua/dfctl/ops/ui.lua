-- Scripted UI input through DFHack's own viewscreen input simulator.
-- This is a fallback for screens/menus; normal play uses domain operations.
local util = require('dfctl.util')
local gui = require('gui')

local M = {}

local function cur_screen()
    local ok, scr = pcall(dfhack.gui.getCurViewscreen)
    if ok and scr then return scr end
    return nil
end

local function screen_type()
    local s = cur_screen()
    return s and tostring(s._type) or nil
end

local function send(keys)
    local scr = cur_screen()
    if not scr then return nil, 'cannot access current viewscreen' end
    local ok, err = pcall(gui.simulateInput, scr, keys)
    if not ok then return nil, 'simulateInput failed: ' .. tostring(err) end
    return true
end

M["ui.click"] = function(args, ctx)
    local x, e = util.integer(args.x, 'x', { min = 0 })
    if not x then return nil, e end
    local y
    y, e = util.integer(args.y, 'y', { min = 0 })
    if not y then return nil, e end
    local button = args.button or 'left'
    local map = { left = '_MOUSE_L', right = '_MOUSE_R', middle = '_MOUSE_M' }
    local key = map[button]
    if not key then return nil, 'button must be left, right, or middle' end
    local sw, sh = dfhack.screen.getWindowSize()
    if x >= sw or y >= sh then
        return nil, ('click (%d,%d) is outside the %dx%d DF screen'):format(x, y, sw, sh)
    end
    local oldx, oldy = df.global.gps.mouse_x, df.global.gps.mouse_y
    df.global.gps.mouse_x, df.global.gps.mouse_y = x, y
    local ok, err = send(key)
    if not ok then
        df.global.gps.mouse_x, df.global.gps.mouse_y = oldx, oldy
        return nil, err
    end
    return { clicked = true, x = x, y = y, button = button, screen = screen_type() }
end

-- When the game last drew a frame (it keeps this itself, paused or not): a caller
-- watches it change to wait for the game instead of the clock.
M["ui.frame"] = function(args, ctx)
    return { drawn_at = df.global.enabler.gframe_last }
end

M["ui.press"] = function(args, ctx)
    local key = args.key
    if type(key) ~= 'string' or #key == 0 then return nil, 'key must be an interface_key name or table' end
    local ok, err = send(key)
    if not ok then return nil, err end
    return { sent = key, screen = screen_type() }
end


-- Read the current DF screen text buffer (no OCR, no X11). This is used by
-- host-side wait/click helpers to react to actual UI state instead of sleeps.
M["ui.reveal"] = function(args, ctx)
    if not dfhack.isMapLoaded() then return nil, 'no map loaded' end
    local p, e = util.pos(args)
    if not p then return nil, e end
    local center, ce = util.bool_arg(args.center, 'center', true)
    if center == nil then return nil, ce end
    local highlight, he = util.bool_arg(args.highlight, 'highlight', false)
    if highlight == nil then return nil, he end
    local ok, err = pcall(dfhack.gui.revealInDwarfmodeMap, p, center, highlight)
    if not ok then return nil, 'reveal failed: ' .. tostring(err) end
    local scr = cur_screen()
    local focus = nil
    pcall(function()
        local f = dfhack.gui.getCurFocus(true)
        if type(f) == 'table' then focus = table.concat(f, '/') else focus = tostring(f) end
    end)
    return {
        target = { x = p.x, y = p.y, z = p.z },
        center = center,
        highlight = highlight,
        view = { x = df.global.window_x, y = df.global.window_y, z = df.global.window_z },
        screen = scr and tostring(scr._type) or nil,
        focus = focus,
    }
end

-- The screen as one CP437 byte string per row, one byte per column.
local function screen_rows()
    local w, h = dfhack.screen.getWindowSize()
    local rows = {}
    for y = 0, h - 1 do
        local chars = {}
        for x = 0, w - 1 do
            local ok, pen = pcall(dfhack.screen.readTile, x, y)
            local ch = ' '
            if ok and pen then
                local c = pen.ch
                if type(c) == 'number' then
                    if c >= 1 and c <= 255 then ch = string.char(c) end
                elseif type(c) == 'string' and #c > 0 then
                    ch = c:sub(1, 1)
                end
            end
            chars[#chars + 1] = ch
        end
        rows[#rows + 1] = table.concat(chars)
    end
    return rows, w, h
end

M["ui.text"] = function(args, ctx)
    local rows, w, h = screen_rows()
    local lines = {}
    for i, row in ipairs(rows) do
        row = row:gsub('%s+$', '')
        lines[i] = util.utf8(row)
    end
    return { width = w, height = h, screen = screen_type(), lines = lines, text = table.concat(lines, '\n') }
end

-- The embark map's site panel: the box in the top right corner, as drawn.
M["embark.info"] = function(args, ctx)
    local screen = screen_type()
    if not (screen and screen:find('viewscreen_choose_start_sitest', 1, true)) then
        return nil, ('not on the embark map (screen: %s)'):format(tostring(screen))
    end
    local rows, w = screen_rows()
    local top_left, top_right, bottom_left, side = '\218', '\191', '\192', '\179'
    local left
    if rows[1]:sub(w, w) == top_right then
        for x = w - 1, 1, -1 do
            if rows[1]:sub(x, x) == top_left then left = x break end
        end
    end
    local lines = {}
    if left then
        for y = 2, #rows do
            local edge = rows[y]:sub(left, left)
            if edge == bottom_left then
                return { site = lines }
            end
            if edge ~= side then break end
            local text = rows[y]:sub(left + 1, w - 1):match('^%s*(.-)%s*$')
            -- The search panel takes the same corner; only it has boxes inside.
            if text:find(top_left, 1, true) then
                return nil, 'the "Find embark location" search panel is covering the site panel; click that button again to close it'
            end
            if text ~= '' then lines[#lines + 1] = util.utf8(text) end
        end
    end
    return nil, 'no site panel in the top right corner; close any open search or dialog, or see ui.text'
end

-- The note the agent-note overlay shows, kept with the fort's save.
M["ui.agent_note"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local note = dfhack.persistent.getSiteData('dfctl-agent-note') or {}
    local now = df.global.cur_year * 403200 + df.global.cur_year_tick
    local changed = false
    for _, key in ipairs({ 'goal', 'doing' }) do
        if args[key] ~= nil then
            local text, e = util.str(args[key], key, { minlen = 0, maxlen = 200 })
            if not text then return nil, e end
            if key == 'goal' and text ~= note.goal then note.goal_tick = now end
            note[key], changed = text, true
        end
    end
    if changed then dfhack.persistent.saveSiteData('dfctl-agent-note', note) end
    local goal = note.goal ~= '' and note.goal or nil
    return { goal = goal, goal_age_days = goal and (now - note.goal_tick) // 1200 or nil,
        doing = note.doing }
end

M._meta = {
    ["embark.info"] = { read = true, description = "Embark map only: the panel for the site now selected (climate, trees, water, soil, aquifer, metals, flux, neighbours); choose and embark with ui.click" },
    ["ui.agent_note"] = { read = false, description = "Set or read the on-screen note for someone watching: goal (kept until changed; \"\" removes it) and doing", params = { "goal", "doing" } },
    ["ui.click"] = { read = false, description = "Click a DF viewscreen at grid x,y (fallback UI input)", params = { "x", "y", "button" } },
    ["ui.frame"] = { read = true, description = "Stamp of the last frame drawn; with --wait, returns once the game has drawn new ones (wait on this after input, not on the clock)" },
    ["ui.press"] = { read = false, description = "Press a DF interface key on the current viewscreen", params = { "key" } },
    ["ui.reveal"] = { read = false, description = "Center/scroll the fortress map view on x,y,z (moves the visible Z level); optional highlight", params = { "x", "y", "z", "center=true", "highlight=false" } },
    ["ui.text"] = { read = true, description = "Read the current DF screen text buffer (no OCR/X11)" },
}

return M
