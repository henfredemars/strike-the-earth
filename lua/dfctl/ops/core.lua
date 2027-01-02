-- The basics every session uses: status, pausing and timed pulses, saving,
-- announcements, fort settings and the list of operations.
local util = require('dfctl.util')

local M = {}

local function focus_string()
    local ok, f = pcall(dfhack.gui.getCurFocus, true)
    if not ok then return nil end
    if type(f) == 'table' then
        local parts = {}
        for i = 1, #f do parts[#parts + 1] = tostring(f[i]) end
        return table.concat(parts, '/')
    end
    return tostring(f)
end

local function current_screen()
    local ok, scr = pcall(dfhack.gui.getCurViewscreen)
    if ok and scr and scr._type then return tostring(scr._type) end
    return nil
end

local function pause_state()
    if not dfhack.isWorldLoaded() then return nil end
    local ok, p = pcall(dfhack.world.ReadPauseState)
    if ok then return p end
    return nil
end

-- Raw engine pause flag (unlike ReadPauseState, does not include the
-- effective pause when a full-screen panel obscures the map).
local function raw_pause_state()
    if not dfhack.isWorldLoaded() then return nil end
    return df.global.pause_state and true or false
end

local function panel_obscures_map()
    local effective = pause_state()
    local raw = raw_pause_state()
    return effective == true and raw == false
end

local function date_info()
    if not dfhack.isWorldLoaded() then return nil end
    local out = {}
    local ok
    ok, out.year = pcall(dfhack.world.ReadCurrentYear); if not ok then out.year = nil end
    ok, out.month = pcall(dfhack.world.ReadCurrentMonth); if not ok then out.month = nil end
    ok, out.day = pcall(dfhack.world.ReadCurrentDay); if not ok then out.day = nil end
    ok, out.tick = pcall(dfhack.world.ReadCurrentTick); if not ok then out.tick = nil end
    return out
end

M["core.catalog"] = function(args, ctx)
    local registry = require('dfctl.registry')
    local out = {}
    for name, op in pairs(registry.ops) do
        if (not op.test_only or ctx.test_mode) then
            out[#out + 1] = {
                name = name,
                description = op.description or '',
                read = op.read and true or false,
                player_equivalent = op.player_equivalent ~= false,
                test_only = op.test_only and true or false,
                params = op.params or {},
            }
        end
    end
    table.sort(out, function(a, b) return a.name < b.name end)
    return { count = #out, operations = out }
end

M["core.status"] = function(args, ctx)
    local loaded = dfhack.isWorldLoaded()
    local map = dfhack.isMapLoaded()
    local fort = map and dfhack.world.isFortressMode() or false
    local w, h = dfhack.screen.getWindowSize()
    local mx, my = dfhack.screen.getMousePos()
    local out = {
        world_loaded = loaded,
        map_loaded = map,
        fortress_mode = fort,
        paused = pause_state(),
        raw_paused = raw_pause_state(),
        panel_obscures_map = panel_obscures_map(),
        screen = current_screen(),
        focus = focus_string(),
        window = { width = w, height = h },
        mouse = { x = mx, y = my },
        save_path = dfhack.getSavePath(),
        world = util.world_name(),
        fort = fort and util.fort_name() or nil,
        date = date_info(),
        frame_counter = loaded and df.global.world.frame_counter or nil,
        map_size = map and (function()
            local x, y, z = dfhack.maps.getTileSize()
            return { x = x, y = y, z = z }
        end)() or nil,
        map_view = {
            x = df.global.window_x,
            y = df.global.window_y,
            z = df.global.window_z,
        },
    }
    if fort then
        local ok, citizens = pcall(dfhack.units.getCitizens)
        if ok then out.citizens = #citizens end
    end
    return out
end

local function set_pause(want, ctx)
    if not dfhack.isWorldLoaded() then return nil, 'no world loaded' end
    dfhack.world.SetPauseState(want)
    local now = pause_state()
    if now ~= want then
        if want == false and panel_obscures_map() then
            return nil, ('cannot unpause: a full-screen panel obscures the map (focus: %s); close it first'):format(tostring(focus_string()))
        end
        return nil, ('could not set pause state to %s (reported %s)'):format(tostring(want), tostring(now))
    end
    return { paused = now, changed = true }
end

M["core.pause"] = function(args, ctx)
    return set_pause(true, ctx)
end

-- Pulse state lives in package.loaded, shared by every dfctl call in the same DF
-- process. A generation counter makes stale timers harmless.
local pulse = package.loaded['dfctl.pulse']
if not pulse then
    pulse = { gen = 0, active = false }
    package.loaded['dfctl.pulse'] = pulse
end

-- Calendar ticks since year 0. With timestream, one frame can be several ticks,
-- so time is counted on the calendar, never on frame_counter.
local function calendar_now()
    if not dfhack.isWorldLoaded() then return nil end
    return df.global.cur_year * 403200 + df.global.cur_year_tick
end

local function cancel_timer(id)
    if id then pcall(dfhack.timeout_active, id, nil) end
end

local function stop_pulse(reason)
    if not pulse.active then return end
    pulse.active = false
    pulse.reason = reason
    pulse.ended_frame = dfhack.isWorldLoaded() and df.global.world.frame_counter or nil
    pulse.ended_calendar = calendar_now()
    local tick_id, frame_id, cond_id = pulse.tick_id, pulse.frame_id, pulse.cond_id
    pulse.tick_id, pulse.frame_id, pulse.cond_id = nil, nil, nil
    cancel_timer(tick_id)
    cancel_timer(frame_id)
    cancel_timer(cond_id)
    if dfhack.isWorldLoaded() then
        pcall(dfhack.world.SetPauseState, true)
    end
end

local function notice_snapshot()
    local snap = {}
    local ann = df.global.world.status and df.global.world.status.announcements or {}
    for i = 0, #ann - 1 do
        local a = ann[i]
        if a then
            local key = a.id or (1000000 + i)
            snap[key] = tonumber(a.repeat_count) or 0
        end
    end
    return snap
end

local function collect_new_notices(snapshot, ignore_patterns)
    local out = {}
    local ann = df.global.world.status and df.global.world.status.announcements or {}
    for i = 0, #ann - 1 do
        local a = ann[i]
        if a then
            local key = a.id or (1000000 + i)
            local repeats = tonumber(a.repeat_count) or 0
            local before = snapshot[key]
            if before == nil or repeats > before then
                local text = a.text and util.utf8(tostring(a.text)) or ''
                local ignored = false
                local lower = text:lower()
                for _, pat in ipairs(ignore_patterns or {}) do
                    if pat ~= '' and lower:find(tostring(pat):lower(), 1, true) then ignored = true; break end
                end
                if not ignored then
                    local at = nil -- where the player would be taken by clicking it
                    if a.pos and a.pos.x >= 0 then at = { x = a.pos.x, y = a.pos.y, z = a.pos.z } end
                    out[#out + 1] = { id = a.id, text = text, type = tostring(a._type or ''), repeat_count = repeats, pos = at }
                end
            end
        end
    end
    table.sort(out, function(a, b) return (a.id or 0) < (b.id or 0) end)
    return out
end

local DEFAULT_IGNORE_NOTICES = {
    'has been completed',
    'has been appointed to the position',
    'cancels ',
    'unable to complete',
    'there is nothing to catch in the',
    'has become a ',
    ' has grown to become ',
}

local function normalize_ignore_notices(args)
    local out = {}
    local use_defaults, uerr = util.bool_arg(args.default_ignore_notices, 'default_ignore_notices', true)
    if use_defaults == nil then return nil, uerr end
    if use_defaults ~= false then
        for _, v in ipairs(DEFAULT_IGNORE_NOTICES) do out[#out + 1] = v end
    end
    local raw = args.ignore_notices or args.notice_blacklist
    if raw == nil then return out end
    if type(raw) == 'string' then raw = { raw } end
    if type(raw) ~= 'table' then
        return nil, 'ignore_notices must be a string or an array of strings'
    end
    for i, v in ipairs(raw) do
        if type(v) ~= 'string' then
            return nil, ('ignore_notices[%d] must be a string'):format(i)
        end
        out[#out + 1] = v
    end
    return out
end

-- Turn "job_gone:12,order_validated:3" into a function that is true once every
-- condition holds; core.pulse polls it and pauses the game then.
local function make_until_checker(spec)
    if type(spec) ~= 'string' or spec == '' then return nil, 'until must be a non-empty condition string' end
    local checks = {}
    for token in spec:gmatch('[^,]+') do
        token = token:match('^%s*(.-)%s*$')
        local kind, arg = token:match('^([%w_]+):(.+)$')
        if not kind then return nil, 'invalid until token: ' .. token end
        local supported = { job_gone = true, job_present = true, jobs_empty = true, order_gone = true, order_validated = true, order_active = true }
        if not supported[kind] then
            return nil, 'unknown until condition: ' .. token
                .. ' (supported: job_gone:<id>, job_present:<id>, jobs_empty:<building_id>, order_gone:<id>, order_validated:<id>, order_active:<id>)'
        end
        local num = tonumber(arg)
        if not num or num < 0 or num ~= math.floor(num) then
            return nil, 'invalid id/value in until token: ' .. token
        end
        checks[#checks + 1] = { kind = kind, id = num }
    end
    if #checks == 0 then return nil, 'until must contain at least one condition' end
    return function()
        for _, c in ipairs(checks) do
            if c.kind == 'job_gone' or c.kind == 'job_present' then
                local found = false
                local node = df.global.world.jobs.list.next
                while node do
                    if node.item and node.item.id == c.id then found = true; break end
                    node = node.next
                end
                if c.kind == 'job_gone' and found then return false end
                if c.kind == 'job_present' and not found then return false end
            elseif c.kind == 'jobs_empty' then
                local node = df.global.world.jobs.list.next
                while node do
                    local j = node.item
                    if j then
                        local ok, holder = pcall(dfhack.job.getHolder, j)
                        if ok and holder and holder.id == c.id then return false end
                    end
                    node = node.next
                end
            elseif c.kind == 'order_gone' or c.kind == 'order_validated' or c.kind == 'order_active' then
                local o = nil
                local all = df.global.world.manager_orders.all
                for i = 0, #all - 1 do
                    if all[i] and all[i].id == c.id then o = all[i]; break end
                end
                if c.kind == 'order_gone' and o then return false end
                if c.kind == 'order_validated' and o and not o.status.validated then return false end
                if c.kind == 'order_active' and (not o or not o.status.active) then return false end
            end
        end
        return true
    end
end

local function arm_until(gen, checker, bail_on_notice, start_notice_snapshot, ignore_notices)
    local function step()
        if pulse.gen ~= gen or not pulse.active then return end
        if checker then
            local ok, met = pcall(checker)
            if ok and met then
                stop_pulse('condition')
                return
            end
        end
        if bail_on_notice then
            local notices = collect_new_notices(start_notice_snapshot, ignore_notices)
            if #notices > 0 then
                pulse.notice = notices[1]
                pulse.notices = notices
                stop_pulse('notice')
                return
            end
        end
        local ok2, id = pcall(dfhack.timeout, 1, 'frames', step)
        if ok2 and id then pulse.cond_id = id end
    end
    local ok, id = pcall(dfhack.timeout, 1, 'frames', step)
    if not ok or not id then return nil, 'could not arm condition/notice watchdog' end
    pulse.cond_id = id
    return true
end

local function arm_pulse(gen, ticks, frames, seconds)
    local function guard(reason)
        return function()
            if pulse.gen ~= gen then return end
            stop_pulse(reason)
        end
    end
    local ok, id = pcall(dfhack.timeout, frames, 'frames', guard('wall_clock'))
    if not ok or not id then return nil, 'could not arm wall-clock pulse watchdog' end
    pulse.frame_id = id
    if ticks then
        local target = calendar_now() + ticks
        local function check()
            if pulse.gen ~= gen or not pulse.active then return end
            if calendar_now() >= target then
                stop_pulse('ticks')
                return
            end
            local again, tid = pcall(dfhack.timeout, 1, 'frames', check)
            if again and tid then pulse.tick_id = tid else stop_pulse('tick_timer_failed') end
        end
        local ok2, tid = pcall(dfhack.timeout, 1, 'frames', check)
        if not ok2 or not tid then
            cancel_timer(id)
            pulse.frame_id = nil
            return nil, 'could not arm tick pulse timer'
        end
        pulse.tick_id = tid
        pulse.target_tick = df.global.cur_year_tick + ticks
    end
    return true
end

-- Let the game run for a bounded while, then pause it: the only way time passes.
-- It stops at whichever comes first: the requested ticks (game time), the `until`
-- condition, a new notice (when bail_on_notice), or a real-time watchdog, so a
-- stalled or slow game can never be left running. The call returns at once; poll
-- core.pulse_state to see it end.
M["core.pulse"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end

    local until_check = nil
    if args["until"] ~= nil then
        local err2
        until_check, err2 = make_until_checker(args["until"])
        if not until_check then return nil, err2 end
    end
    local bail_on_notice = false
    if args.bail_on_notice ~= nil then
        local b = util.bool(args.bail_on_notice, nil)
        if b == nil then return nil, 'bail_on_notice must be boolean' end
        bail_on_notice = b
    elseif args["until"] ~= nil then
        bail_on_notice = true
    end
    local ignore_notices, ierr = normalize_ignore_notices(args)
    if not ignore_notices then return nil, ierr end
    local max_seconds = (until_check or bail_on_notice) and 300 or 5
    local seconds, err = util.number(args.seconds, 'seconds', { min = 0.05, max = max_seconds })
    if args.seconds ~= nil and not seconds then return nil, err end
    seconds = seconds or ((until_check or bail_on_notice) and 60 or 1)
    local ticks
    if args.ticks ~= nil then
        local e
        ticks, e = util.integer(args.ticks, 'ticks', { min = 1, max = 5000 })
        if not ticks then return nil, e end
    end
    -- The wall-clock watchdog uses raw render frames. At the configured
    -- G_FPS_CAP=50, 60 frames is about 1.2 s; add a small margin.
    local frames = math.ceil(seconds * 60) + 2

    -- A new pulse replaces one still running. The generation number lets timers left
    -- over from an earlier pulse recognise that they are stale and do nothing.
    if pulse.active then
        cancel_timer(pulse.tick_id)
        cancel_timer(pulse.frame_id)
        cancel_timer(pulse.cond_id)
        pulse.active = false
    end
    pulse.gen = pulse.gen + 1
    local gen = pulse.gen
    if not dfhack.isWorldLoaded() then return nil, 'no world loaded' end

    local start_frame = df.global.world.frame_counter
    pulse.active = true
    pulse.started_frame = start_frame
    pulse.started_calendar = calendar_now()
    pulse.ended_calendar = nil
    pulse.target_tick = nil
    pulse.seconds = seconds
    pulse.frames = frames
    pulse.ticks = ticks
    pulse.reason = nil
    pulse.until_spec = args["until"]
    pulse.cond_id = nil
    pulse.notice = nil
    pulse.notices = nil
    pulse.bail_on_notice = bail_on_notice
    pulse.ignore_notices = ignore_notices
    pulse.start_notice_snapshot = notice_snapshot()
    local armed, aerr = arm_pulse(gen, ticks, frames, seconds)
    if not armed then
        pulse.active = false
        dfhack.world.SetPauseState(true)
        return nil, aerr
    end
    dfhack.world.SetPauseState(false)
    if raw_pause_state() then
        stop_pulse('failed_to_unpause')
        return nil, 'game did not unpause (engine pause flag still set)'
    end
    if panel_obscures_map() then
        stop_pulse('panel_obscures_map')
        return nil, ('game is effectively paused because a full-screen panel obscures the map (focus: %s); close it before pulsing'):format(tostring(focus_string()))
    end
    if until_check or bail_on_notice then
        local ok3, aerr3 = arm_until(gen, until_check, bail_on_notice, pulse.start_notice_snapshot, ignore_notices)
        if not ok3 then
            stop_pulse('failed_to_arm_condition')
            return nil, aerr3
        end
    end
    return {
        started = true,
        start_frame = start_frame,
        target_tick = pulse.target_tick,
        ticks = ticks,
        seconds = seconds,
        until_spec = args["until"],
        bail_on_notice = bail_on_notice,
        ignore_notices = ignore_notices,
        watchdog_frames = frames,
        message = args["until"]
            and ('Game is running; it will pause when condition met (' .. tostring(args["until"]) .. '), on any new notice, or after the timeout.')
            or 'Game is running; it will pause automatically. Poll core.status after the window.',
    }
end

M["core.pulse_state"] = function(args, ctx)
    return {
        active = pulse.active,
        started_frame = pulse.started_frame,
        target_tick = pulse.target_tick,
        ticks = pulse.ticks,
        seconds = pulse.seconds,
        until_spec = pulse.until_spec,
        bail_on_notice = pulse.bail_on_notice,
        ignore_notices = pulse.ignore_notices,
        notice = pulse.notice,
        notices = pulse.notices,
        reason = pulse.reason,
        ended_frame = pulse.ended_frame,
        ticks_elapsed = pulse.started_calendar
            and ((pulse.ended_calendar or calendar_now() or pulse.started_calendar) - pulse.started_calendar) or nil,
        current_frame = dfhack.isWorldLoaded() and df.global.world.frame_counter or nil,
        paused = pause_state(),
        raw_paused = raw_pause_state(),
        panel_obscures_map = panel_obscures_map(),
    }
end

M["core.save"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    if pulse.active then
        return nil, 'a pulse is active; wait for the game to auto-pause before saving'
    end
    if panel_obscures_map() then
        return nil, ('cannot save: a full-screen panel obscures the map (focus: %s); close it first'):format(tostring(focus_string()))
    end
    local was_paused = pause_state()
    -- DFHack's quicksave sets an autosave request that is processed while the
    -- game is running. Keep the game unpaused through the save, then auto-pause
    -- via a frame watchdog so a save request cannot leave the fort running.
    if was_paused then dfhack.world.SetPauseState(false) end
    local ok, err = pcall(dfhack.run_script, 'quicksave')
    if not ok then
        if was_paused then pcall(dfhack.world.SetPauseState, true) end
        return nil, 'quicksave failed: ' .. tostring(err)
    end
    local watchdog_ok, wid = pcall(dfhack.timeout, 200, 'frames', function()
        if dfhack.isWorldLoaded() then pcall(dfhack.world.SetPauseState, true) end
    end)
    if not watchdog_ok or not wid then
        if was_paused then pcall(dfhack.world.SetPauseState, true) end
        return nil, 'could not arm save auto-pause watchdog'
    end
    return {
        requested = true,
        was_paused = was_paused,
        unpaused_for_save = true,
        auto_pause_scheduled = true,
        watchdog_frames = 200,
        note = 'DFHack quicksave is running; the game will auto-pause after the save window',
    }
end

-- Small helper for the UI fallback and tests.

local function announcement_brief(a, source)
    local text = a.text and util.utf8(tostring(a.text)) or ''
    if text == '' then return nil end
    return {
        source = source,
        id = a.id,
        text = text,
        repeat_count = a.repeat_count,
        year = a.year,
        time = a.time,
        type = a.type,
    }
end

local function collect_notices(vec, limit, source)
    local out = {}
    if not vec then return out end
    local n = #vec
    local first = math.max(0, n - limit)
    for i = first, n - 1 do
        local a = vec[i]
        if a then
            local b = announcement_brief(a, source)
            if b then
                b.index = i
                out[#out + 1] = b
            end
        end
    end
    return out
end

M["core.announcements"] = function(args, ctx)
    if not dfhack.isWorldLoaded() then return nil, 'no world loaded' end
    local limit, le = util.integer(args.limit or 20, 'limit', { min = 0, max = 1000 })
    if not limit then return nil, le end
    local reports_limit, rle = util.integer(args.reports_limit ~= nil and args.reports_limit or limit, 'reports_limit', { min = 0, max = 1000 })
    if not reports_limit then return nil, rle end
    local status = df.global.world.status
    local ann = status and status.announcements or {}
    local reports = status and status.reports or {}
    local announcements = collect_notices(ann, limit, 'announcement')
    local report_list = collect_notices(reports, reports_limit, 'report')
    local alert_total = 0
    if status and status.announcement_alert then
        for i = 0, #status.announcement_alert - 1 do
            local a = status.announcement_alert[i]
            alert_total = alert_total + #a.announcement_id + #a.report_unid
        end
    end
    return {
        count = #announcements,
        total = #ann,
        announcements = announcements,
        report_count = #report_list,
        report_total = #reports,
        reports = report_list,
        -- Every notice the player can see in the UI lives in announcements or
        -- the finite report log; expose both so clearing cannot silently miss
        -- older UI entries that have aged out of the announcement buffer.
        visible_total = #ann + #reports,
        -- The clickable notification buttons are stored separately in
        -- status.announcement_alert; they persist after a notice leaves the
        -- announcement/report buffers unless explicitly dismissed too.
        alert_total = alert_total,
    }
end

-- Dismiss notices. A notice lives in up to four places, and all must be cleared or
-- the screen keeps showing it: the announcements list, the reports list, the ids
-- inside each alert button (status.announcement_alert, one button per category) and
-- the list of ids those buttons were raised for. An alert left with no ids still
-- shows its button, so it is removed too.
M["core.clear_announcements"] = function(args, ctx)
    if not dfhack.isWorldLoaded() then return nil, 'no world loaded' end
    local status = df.global.world.status
    if not status then return nil, 'world status unavailable' end
    local ann = status.announcements
    local reports = status.reports
    local alerts = status.announcement_alert
    local alert_buttons = status.alert_button_announcement_id
    local ids = {}
    if args.id ~= nil then ids[#ids + 1] = args.id end
    if type(args.ids) == 'table' then
        for _, v in ipairs(args.ids) do ids[#ids + 1] = v end
    elseif args.ids ~= nil then
        return nil, 'ids must be an array'
    end
    for i, v in ipairs(ids) do
        local n = tonumber(v)
        if not n or n ~= math.floor(n) then return nil, 'ids[' .. i .. '] must be an integer' end
        ids[i] = n
    end
    local want_all = util.bool(args.all, false)
    if want_all == nil then return nil, 'all must be boolean' end
    local text = args.text and tostring(args.text):lower() or nil
    local dry = util.bool(args.dry_run, false)
    -- echoing every cleared notice back once ran to a megabyte; counts are enough
    local verbose = util.bool(args.verbose, false)
    if verbose == nil then return nil, 'verbose must be boolean' end
    if dry == nil then return nil, 'dry_run must be boolean' end
    local days
    if args.older_than_days ~= nil then
        local de
        days, de = util.integer(args.older_than_days, 'older_than_days', { min = 0 })
        if not days then return nil, de end
    end
    if not want_all and not days and #ids == 0 and (not text or text == '') then
        return nil, 'specify ids=[...], text="substring", older_than_days=N, or all=true'
    end
    -- a day is 1200 ticks, a year 336 days
    local function old(a)
        return (df.global.cur_year - a.year) * 403200 + df.global.cur_year_tick - a.time > days * 1200
    end
    -- an alert can outlive the report it points to
    local function old_id(id)
        if not days then return false end
        local r = df.report.find(id)
        return not r or old(r)
    end
    -- combat, sparring and hunting alerts hold a unit instead: its latest report dates it
    local function old_unit(alert, j)
        if not days then return false end
        local unit = df.unit.find(alert.report_unid[j])
        if not unit then return true end
        local log = unit.reports.log[alert.report_unit_announcement_category[j]]
        return #log == 0 or old_id(log[#log - 1])
    end
    if want_all and (#ids > 0 or (text and text ~= '')) then
        ctx.warn('all=true ignores ids/text and clears every announcement, report, and alert entry')
    end
    local id_set = {}
    for _, n in ipairs(ids) do id_set[n] = true end
    local function matches(a)
        if not a then return false end
        if want_all then return true end
        if a.id and id_set[a.id] then return true end
        if days and old(a) then return true end
        if text and #text > 0 then
            local t = a.text and util.utf8(tostring(a.text)):lower() or ''
            if t:find(text, 1, true) then return true end
        end
        return false
    end
    -- First find what matches, so a dry run can report it without changing anything.
    local matched, matched_ids = {}, {}
    local function scan(vec, source)
        if not vec then return end
        for i = #vec - 1, 0, -1 do
            local a = vec[i]
            if matches(a) then
                local txt = a.text and util.utf8(tostring(a.text)) or ''
                matched[#matched + 1] = { source = source, id = a.id, text = txt }
                if a.id then matched_ids[a.id] = true end
            end
        end
    end
    scan(ann, 'announcement')
    scan(reports, 'report')
    -- The clickable notification/alert buttons live in a separate structure
    -- (status.announcement_alert) and are NOT removed when a report leaves the
    -- announcement/report buffers.  Clear the matching ids there as well, or
    -- the UI keeps showing already-dismissed notices forever.  Also match ids
    -- supplied explicitly even if their report has already left the buffer.
    local function alert_id_matches(id)
        if id == nil then return false end
        return want_all or id_set[id] == true or matched_ids[id] == true or old_id(id)
    end
    local function unit_entry_matches(a, j)
        local id = a.report_unid[j]
        return want_all or id_set[id] == true or matched_ids[id] == true or old_unit(a, j)
    end
    local function count_alert_matches()
        local n = 0
        if alerts then
            for i = 0, #alerts - 1 do
                local a = alerts[i]
                for j = 0, #a.announcement_id - 1 do
                    if alert_id_matches(a.announcement_id[j]) then n = n + 1 end
                end
                for j = 0, #a.report_unid - 1 do
                    if unit_entry_matches(a, j) then n = n + 1 end
                end
            end
        end
        return n
    end
    local matched_alert_ids = count_alert_matches()
    -- An alert with no ids left still shows its button, so it has to go too.
    local function is_empty(a)
        return #a.announcement_id == 0 and #a.report_unid == 0
    end
    local empty_alerts = 0
    if alerts then
        for i = 0, #alerts - 1 do
            if is_empty(alerts[i]) then empty_alerts = empty_alerts + 1 end
        end
    end
    local total_alert_ids = 0
    if alerts then
        for i = 0, #alerts - 1 do
            total_alert_ids = total_alert_ids + #alerts[i].announcement_id + #alerts[i].report_unid
        end
    end
    if #matched == 0 and matched_alert_ids == 0 and empty_alerts == 0 and not want_all then
        return {
            removed = 0, removed_announcements = 0, removed_reports = 0,
            removed_alert_ids = 0, removed_alert_button_ids = 0, removed_alerts = 0,
            remaining = #ann + (reports and #reports or 0),
            remaining_announcements = #ann, remaining_reports = reports and #reports or 0,
            remaining_alert_ids = total_alert_ids, cleared = {}, dry_run = dry,
        }
    end
    if dry then
        local na, nr = 0, 0
        for _, c in ipairs(matched) do if c.source == 'announcement' then na = na + 1 else nr = nr + 1 end end
        local ab = 0
        if alert_buttons then
            for j = 0, #alert_buttons - 1 do
                if want_all or id_set[alert_buttons[j]] or matched_ids[alert_buttons[j]] then ab = ab + 1 end
            end
        end
        return {
            removed = #matched, removed_announcements = na, removed_reports = nr,
            removed_alert_ids = matched_alert_ids, removed_alert_button_ids = ab,
            remaining = #ann + (reports and #reports or 0),
            remaining_announcements = #ann, remaining_reports = reports and #reports or 0,
            remaining_alert_ids = math.max(0, total_alert_ids - matched_alert_ids),
            cleared = (verbose or dry) and matched or nil, dry_run = true,
        }
    end
    local na, nr = 0, 0
    -- Clear the exact entries matched above (without re-matching text against
    -- unrelated entries after indices shift).
    -- Erase from the end so that earlier indices stay valid.
    local ann_doomed, report_doomed = {}, {}
    for i = #ann - 1, 0, -1 do
        local a = ann[i]
        if matches(a) then ann_doomed[#ann_doomed + 1] = i end
    end
    for _, i in ipairs(ann_doomed) do ann:erase(i); na = na + 1 end
    if reports then
        for i = #reports - 1, 0, -1 do
            local a = reports[i]
            if matches(a) then report_doomed[#report_doomed + 1] = i end
        end
        for _, i in ipairs(report_doomed) do reports:erase(i); nr = nr + 1 end
    end
    local removed_alert_ids = 0
    local remaining_alert_ids = 0
    if alerts then
        for i = 0, #alerts - 1 do
            local a = alerts[i]
            for j = #a.announcement_id - 1, 0, -1 do
                if alert_id_matches(a.announcement_id[j]) then
                    a.announcement_id:erase(j)
                    removed_alert_ids = removed_alert_ids + 1
                end
            end
            for j = #a.report_unid - 1, 0, -1 do
                if unit_entry_matches(a, j) then
                    a.report_unid:erase(j)
                    if j < #a.report_unit_announcement_category then
                        a.report_unit_announcement_category:erase(j)
                    end
                    removed_alert_ids = removed_alert_ids + 1
                end
            end
            remaining_alert_ids = remaining_alert_ids
                + #a.announcement_id + #a.report_unid
        end
    end
    local removed_alerts = 0
    if alerts then
        for i = #alerts - 1, 0, -1 do
            local a = alerts[i]
            if is_empty(a) then
                alerts:erase(i)
                a:delete()
                removed_alerts = removed_alerts + 1
            end
        end
    end
    local removed_alert_button_ids = 0
    if alert_buttons then
        for j = #alert_buttons - 1, 0, -1 do
            local id = alert_buttons[j]
            if want_all or id_set[id] or matched_ids[id] then
                alert_buttons:erase(j)
                removed_alert_button_ids = removed_alert_button_ids + 1
            end
        end
    end
    return {
        removed = na + nr,
        removed_announcements = na,
        removed_reports = nr,
        removed_alert_ids = removed_alert_ids,
        removed_alert_button_ids = removed_alert_button_ids,
        removed_alerts = removed_alerts,
        remaining = #ann + (reports and #reports or 0),
        remaining_announcements = #ann,
        remaining_reports = reports and #reports or 0,
        remaining_alert_ids = remaining_alert_ids,
        cleared = verbose and matched or nil,
        dry_run = false,
    }
end

-- The buttons of Labor > Standing orders. Each list gives the setting for the stored value 0, 1, 2...
-- as read off that screen's own labels.
local OFF_ON, KEEP_DUMP = { 'off', 'on' }, { 'save', 'dump' }
local FORBID, PETITION = { 'claim', 'forbid', 'sieges' }, { 'reject', 'prompt', 'accept' }
local STANDING = {
    auto_loom = { 'Workshops', { 'off', 'dyed', 'all' } },
    use_dyed_cloth = { 'Workshops', { 'any', 'dyed' } },
    auto_collect_webs = { 'Workshops', OFF_ON },
    auto_slaughter = { 'Workshops', OFF_ON },
    auto_butcher = { 'Workshops', OFF_ON },
    auto_fishery = { 'Workshops', OFF_ON },
    auto_kitchen = { 'Workshops', OFF_ON },
    auto_tan = { 'Workshops', OFF_ON },
    gather_animals = { 'Hauling', OFF_ON },
    gather_food = { 'Hauling', OFF_ON },
    gather_furniture = { 'Hauling', OFF_ON },
    gather_bodies = { 'Hauling', OFF_ON },
    gather_minerals = { 'Hauling', OFF_ON },
    gather_wood = { 'Hauling', OFF_ON },
    gather_refuse = { 'Refuse', OFF_ON },
    gather_refuse_outside = { 'Refuse', OFF_ON },
    gather_vermin_remains = { 'Refuse', OFF_ON },
    dump_corpses = { 'Refuse', KEEP_DUMP },
    dump_skulls = { 'Refuse', KEEP_DUMP },
    dump_bones = { 'Refuse', KEEP_DUMP },
    dump_shells = { 'Refuse', KEEP_DUMP },
    dump_skins = { 'Refuse', KEEP_DUMP },
    dump_hair = { 'Refuse', KEEP_DUMP },
    dump_other = { 'Refuse', KEEP_DUMP },
    forbid_used_ammo = { 'Forbidding', FORBID },
    forbid_own_dead = { 'Forbidding', FORBID },
    forbid_own_dead_items = { 'Forbidding', FORBID },
    forbid_other_nohunt = { 'Forbidding', FORBID },
    forbid_other_dead_items = { 'Forbidding', FORBID },
    forbid_floor_and_wall_cleaning = { 'Forbidding', FORBID },
    forbid_trap_cleaning = { 'Forbidding', FORBID },
    forbid_rearming_traps = { 'Forbidding', FORBID },
    forbid_cages_from_sprung_traps = { 'Forbidding', FORBID },
    forbid_toppled_building_items = { 'Forbidding', FORBID },
    petition_citizenship = { 'Petitions', PETITION },
    petition_resident_performer = { 'Petitions', PETITION },
    petition_resident_monster_hunter = { 'Petitions', PETITION },
    petition_resident_mercenary = { 'Petitions', PETITION },
    petition_resident_scholar = { 'Petitions', PETITION },
    petition_resident_sanctuary = { 'Petitions', PETITION },
    job_cancel_announce = { 'Other', { 'none', 'some', 'most', 'all' } },
    ignore_damp_stone = { 'Other', { 'cancel', 'continue' } },
    ignore_warm_stone = { 'Other', { 'cancel', 'continue' } },
    farmer_harvest = { 'Other', { 'farmers', 'everyone' } },
    mix_food = { 'Other', OFF_ON },
    zoneonly_drink = { 'Other', { 'prefer', 'only' } },
    zoneonly_fish = { 'Other', { 'prefer', 'only' } },
}

local function setting_of(name)
    return STANDING[name][2][df.global['standing_orders_' .. name] + 1]
end

M["core.standing_orders"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local out = {}
    for _, name in ipairs(util.sorted_keys(STANDING)) do
        out[#out + 1] = { name = name, tab = STANDING[name][1], setting = setting_of(name),
            choices = table.concat(STANDING[name][2], '|') }
    end
    return { orders = out }
end

M["core.set_standing_order"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local name, e = util.str(args.name, 'name', { minlen = 1 }); if not name then return nil, e end
    if not STANDING[name] then return nil, 'no standing order "' .. name .. '": see core.standing_orders' end
    local choices = STANDING[name][2]
    for i, word in ipairs(choices) do
        if word == tostring(args.setting) then
            local before = setting_of(name)
            df.global['standing_orders_' .. name] = i - 1
            return { name = name, before = before, setting = setting_of(name) }
        end
    end
    return nil, ('setting for %s must be one of: %s'):format(name, table.concat(choices, ', '))
end

M._meta = {
    ["core.standing_orders"] = { read = true, description = "The Standing orders screen: each order's tab, current setting and choices", params = {} },
    ["core.set_standing_order"] = { read = false, description = "Change one standing order, as its button does", params = { "name", "setting" } },
    ["core.status"] = { read = true, description = "World/fort status, pause state, date, map size, screen, window, mouse" },
    ["core.catalog"] = { read = true, description = "List available dfctl operations" },
    ["core.pause"] = { read = false, description = "Pause the game" },
    ["core.pulse"] = { read = false, description = "Bounded unpause with in-game auto-pause; optional until condition string with comma-separated AND checks: job_gone:<id>, job_present:<id>, jobs_empty:<building_id>, order_gone:<id>, order_validated:<id>, order_active:<id> (use with bin/dfctl --wait)", params = { "seconds", "ticks", "until", "bail_on_notice", "ignore_notices", "default_ignore_notices", "notice_blacklist" } },
    ["core.pulse_state"] = { read = true, description = "Current/last pulse state" },
    ["core.save"] = { read = false, description = "Request a DFHack quicksave, then auto-pause after the save window" },
    ["core.announcements"] = { read = true, description = "Player-visible notices: recent announcements plus the report log (which can retain older UI entries), with ids/sources/repeat counts; clear addressed items with core.clear_announcements", params = { "limit", "reports_limit" } },
    ["core.clear_announcements"] = { read = false, description = "Clear addressed notices from BOTH announcements and reports by ids, text substring, older_than_days=N (game days), or all=true (all=true clears both buffers completely; warns when combined with ids/text; dry_run supported; reports counts per source)", params = { "verbose=false", "ids", "id", "text", "older_than_days", "all", "dry_run" } },
}

return M
