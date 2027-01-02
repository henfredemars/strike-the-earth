-- Noble/administrator appointment (player-equivalent to the nobles screen).
-- Assigning a citizen to an entity position creates the assignment link the
-- game uses for manager work orders, bookkeeping, brokerage, etc.
local util = require('dfctl.util')
local M = {}

local function position_defs(e)
    local by_code, by_id = {}, {}
    for i = 0, #e.positions.own - 1 do
        local d = e.positions.own[i]
        if d then
            by_code[tostring(d.code)] = d
            by_id[d.id] = d
        end
    end
    return by_code, by_id
end

local function find_assignment(e, id)
    for i = 0, #e.positions.assignments - 1 do
        local a = e.positions.assignments[i]
        if a and a.id == id then return a end
    end
    return nil
end

local function in_vector(vec, item)
    for i = 0, #vec - 1 do
        if vec[i] == item then return true end
    end
    return false
end

local function add_responsibilities(e, def, a)
    for resp, held in pairs(def.responsibilities) do
        if held then
            local vec = e.assignments_by_type[resp]
            if vec and not in_vector(vec, a) then vec:insert('#', a) end
        end
    end
end

M._add_responsibilities = add_responsibilities

local function remove_responsibilities(e, def, a)
    for resp, held in pairs(def.responsibilities) do
        if held then
            local vec = e.assignments_by_type[resp]
            if vec then
                for i = #vec - 1, 0, -1 do
                    if vec[i] == a then vec:erase(i) end
                end
            end
        end
    end
end

M._remove_responsibilities = remove_responsibilities

local function hf_name(hf_id)
    if not hf_id or hf_id < 0 then return nil end
    local ok, name = pcall(function()
        local hf = df.historical_figure.find(hf_id)
        if not hf then return nil end
        return util.translate_name(hf.name)
    end)
    if ok and name and name ~= '' then return name end
    return nil
end

local function unit_for_hf(hf_id)
    for _, u in ipairs(dfhack.units.getCitizens()) do
        local ok, n = pcall(dfhack.units.getNemesis, u)
        if ok and n and n.figure and n.figure.id == hf_id then return u end
    end
    return nil
end

local function assignment_brief(e, a, def)
    local u = a.histfig and a.histfig >= 0 and unit_for_hf(a.histfig) or nil
    local req = {}
    if def then
        for _, k in ipairs({ 'required_office', 'required_bedroom', 'required_dining', 'required_tomb' }) do
            local ok, v = pcall(function() return def[k] end)
            if ok and v ~= nil then req[k] = v end
        end
    end
    return {
        assignment_id = a.id,
        position_id = a.position_id,
        position = def and def.code or nil,
        histfig = a.histfig ~= -1 and a.histfig or nil,
        holder = hf_name(a.histfig),
        unit_id = u and u.id or nil,
        squad_id = a.squad_id ~= -1 and a.squad_id or nil,
        vacant = a.histfig == -1,
        active = a.flags.active and true or false,
        requirements = req,
    }
end

local function find_vacant(e, def, prefer_site)
    local fallback
    for i = 0, #e.positions.assignments - 1 do
        local a = e.positions.assignments[i]
        if a and a.position_id == def.id and a.histfig == -1 then
            if a.st_id == -1 then return a end
            if a.st_id == df.global.plotinfo.site_id then return a end
            fallback = fallback or a
        end
    end
    return fallback
end

M["nobles.list"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local e = util.fort_entity()
    if not e then return nil, 'cannot find fortress entity' end
    local vacant_only, ve = util.bool_arg(args.vacant_only, 'vacant_only', false)
    if vacant_only == nil then return nil, ve end
    local _, defs_by_id = position_defs(e)
    local out = {}
    for i = 0, #e.positions.assignments - 1 do
        local a = e.positions.assignments[i]
        if a then
            local b = assignment_brief(e, a, defs_by_id[a.position_id] or nil)
            if not vacant_only or b.vacant then out[#out + 1] = b end
        end
    end
    table.sort(out, function(x, y) return x.assignment_id < y.assignment_id end)
    for _, row in ipairs(vacant_only and {} or M._land_holders()) do
        local b = assignment_brief(row.civ, row.a, row.def)
        b.assignment_id, b.land_holder = nil, true
        out[#out + 1] = b
    end
    return { entity_id = e.id, count = #out, assignments = out }
end

-- Appoint a citizen, doing by hand what the Nobles screen does. A post has two
-- parts: a "position" (the kind, e.g. BROKER, defined by the fort's entity) and an
-- "assignment" (one seat of that kind, held by a historical figure, not a unit).
-- Appointing means: find or make a seat, put the figure in it, link the figure back
-- to the seat, record the history event, and have the game re-evaluate the posts.
M["nobles.assign"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local code, e1 = util.str(args.position or args.position_code, 'position', { minlen = 1 })
    if not code then return nil, e1 end
    code = code:upper()
    local uid, e2 = util.integer(args.unit_id, 'unit_id', { min = 0 })
    if not uid then return nil, e2 end
    local e = util.fort_entity()
    if not e then return nil, 'cannot find fortress entity' end
    local defs, _ = position_defs(e)
    local def = defs[code]
    if not def then
        local codes = util.sorted_keys(defs)
        return nil, 'unknown position: ' .. code .. '; available: ' .. table.concat(codes, ', ')
    end
    if def.flags.HAS_BEEN_REPLACED then
        local now
        for name, d in pairs(defs) do
            if d.id == def.replaced_by then now = name end
        end
        return nil, code .. ' no longer exists here: the game replaced it' .. (now and (', use position=' .. now) or '')
    end
    local u = util.unit_by_id(uid)
    if not u then return nil, 'no unit with id ' .. uid end
    if not dfhack.units.isCitizen(u) then return nil, 'unit is not a citizen' end
    if not dfhack.units.isAlive(u) then return nil, 'unit ' .. uid .. ' is not alive' end
    -- Seats are held by historical figures; a unit's figure is reached through its
    -- "nemesis" record.
    local nok, nem = pcall(dfhack.units.getNemesis, u)
    if not nok or not nem or not nem.figure then
        return nil, 'unit has no historical figure record (cannot hold a noble position)'
    end
    local hf = nem.figure

    -- If the unit already holds this assignment, keep it and just ensure the
    -- link/caches are intact (makes the operation idempotent).
    local a = nil
    local already = false
    for i = 0, #e.positions.assignments - 1 do
        local cand = e.positions.assignments[i]
        if cand and cand.position_id == def.id and cand.histfig == hf.id then
            a = cand
            already = true
            break
        end
    end
    -- def.number is how many may hold the post; negative means any number.
    if not a then a = find_vacant(e, def) end
    local created = false
    if not a then
        -- Respect single-holder positions; multiple-holder positions (number < 0)
        -- can gain another assignment.
        if def.number > 0 then
            return nil, code .. ' already has a holder; vacate it first'
        end
        a = df.entity_position_assignment:new()
        a.id = e.positions.next_assignment_id
        e.positions.next_assignment_id = e.positions.next_assignment_id + 1
        a.position_id = def.id
        a.st_id = -1
        a.flags.active = true
        e.positions.assignments:insert('#', a)
        created = true
    end

    a.histfig = hf.id
    a.histfig2 = hf.id
    a.st_id = -1
    -- A new record reads 0 here, which is a real army controller: the holder walks
    -- off the map to join it and is lost. The game's own posts have -1.
    a.assigned_army_controller_id = -1
    a.flags.active = true
    add_responsibilities(e, def, a)

    -- Grant the position link without removing any other position the dwarf holds.
    local has_link = false
    for i = 0, #hf.entity_links - 1 do
        local link = hf.entity_links[i]
        if df.histfig_entity_link_positionst:is_instance(link)
            and link.entity_id == e.id and link.assignment_id == a.id
        then
            has_link = true
            break
        end
    end
    if not has_link then
        hf.entity_links:insert('#', {
            new = df.histfig_entity_link_positionst,
            entity_id = e.id,
            assignment_id = a.id,
            link_strength = 100,
            start_year = df.global.cur_year,
        })
    end
    -- Match the native appointment history event.
    local world = df.global.world
    world.history.events:insert('#', {
        new = df.history_event_add_hf_entity_linkst,
        id = df.global.hist_event_next_id,
        year = df.global.cur_year,
        seconds = df.global.cur_year_tick,
        civ = e.id,
        histfig = hf.id,
        link_type = df.histfig_entity_link_type.POSITION,
        position_id = def.id,   -- the position, not the assignment
    })
    df.global.hist_event_next_id = df.global.hist_event_next_id + 1

    -- Let the game recalculate the position's activity on its next tick.
    e.flags.evaluate_position_profile_activity = true
    world.flags.an_entity_has_evaluate_position_profile_activity = true
    if code == 'MANAGER' then
        df.global.plotinfo.nobles.manager_cooldown = 0
        df.global.plotinfo.manager_timer = 0
    end

    -- the game leaves the doctor's labors off, and patients then wait
    local enabled
    if code == 'CHIEF_MEDICAL_DWARF' then
        enabled = { 'DIAGNOSE', 'SURGERY', 'BONE_SETTING', 'SUTURING', 'DRESSING_WOUNDS' }
        for _, labor in ipairs(enabled) do u.status.labors[df.unit_labor[labor]] = true end
    end

    -- a militia commander or captain leads the post's squad
    local led = a.squad_id >= 0 and df.squad.find(a.squad_id)
    if led then util.seat_leader(led) end
    pcall(function()
        dfhack.gui.showAnnouncement(
            ('%s has been appointed to the position of %s.'):format(
                util.unit_name(u) or ('unit ' .. uid), code:lower():gsub('_', ' ')),
            COLOR_CYAN, true)
    end)

    local found = find_assignment(e, a.id)
    return {
        assigned = true,
        already_assigned = already,
        created_assignment = created,
        position = code,
        assignment = found and assignment_brief(e, found, def) or nil,
        unit_id = uid,
    }
end

-- Why work orders are not being approved: is there a manager, can they be reached,
-- and do they have the office they work from.
M["nobles.manager_status"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local e = util.fort_entity()
    if not e then return nil, 'cannot find fortress entity' end
    local defs = position_defs(e)
    local out = {
        manager_assigned = false,
        issues = {},
        office = nil,
        manager_cooldown = df.global.plotinfo.nobles.manager_cooldown,
        manager_timer = df.global.plotinfo.manager_timer,
    }
    local mdef = defs.MANAGER
    if not mdef then out.issues[#out.issues + 1] = 'no MANAGER position definition' end
    local ma = nil
    if mdef then
        for i = 0, #e.positions.assignments - 1 do
            local a = e.positions.assignments[i]
            if a and a.position_id == mdef.id and a.histfig ~= -1 then ma = a; break end
        end
    end
    local uid = nil
    if ma then
        out.manager_assigned = true
        out.assignment_id = ma.id
        out.manager_histfig = ma.histfig
        out.manager_name = hf_name(ma.histfig)
        local u = unit_for_hf(ma.histfig)
        if u then
            uid = u.id
            out.manager_unit_id = u.id
            local pok, x, y, z = pcall(dfhack.units.getPosition, u)
            if pok and x then
                out.manager_pos = { x = x, y = y, z = z }
                out.manager_reachable = util.reachable_from_fort({ x = x, y = y, z = z })
            end
        else
            out.issues[#out.issues + 1] = 'manager has no active unit in fort'
        end
    else
        out.issues[#out.issues + 1] = 'no manager assigned'
    end
    if uid then
        local office = nil
        local all = df.global.world.buildings.all
        for i = 0, #all - 1 do
            local b = all[i]
            if b and b:getType() == df.building_type.Civzone
                and b:getSubtype() == df.civzone_type.Office
                and b.assigned_unit_id == uid
            then
                office = {
                    id = b.id,
                    pos = { x = b.x1, y = b.y1, z = b.z },
                    width = b.x2 - b.x1 + 1,
                    height = b.y2 - b.y1 + 1,
                    table_id = nil, chair_id = nil,
                }
                for j = 0, #all - 1 do
                    local furn = all[j]
                    if furn and furn.z == b.z then
                        local ft = furn:getType()
                        if ft == df.building_type.Table or ft == df.building_type.Chair then
                            local fx, fy
                            pcall(function() fx, fy = furn.centerx, furn.centery end)
                            if fx and fx >= b.x1 and fx <= b.x2 and fy >= b.y1 and fy <= b.y2 then
                                if ft == df.building_type.Table then office.table_id = furn.id else office.chair_id = furn.id end
                            end
                        end
                    end
                end
                if not office.table_id then out.issues[#out.issues + 1] = 'office has no built table' end
                if not office.chair_id then out.issues[#out.issues + 1] = 'office has no built chair' end
                break
            end
        end
        out.office = office
        if not office then
            out.issues[#out.issues + 1] = 'manager has no assigned Office zone'
        end
    end
    local orders = df.global.world.manager_orders.all
    local pending, validated = 0, 0
    for i = 0, #orders - 1 do
        local o = orders[i]
        if o then
            if o.status.validated then validated = validated + 1 else pending = pending + 1 end
        end
    end
    out.orders_total = #orders
    out.orders_validated = validated
    out.orders_pending_validation = pending
    out.ready = out.manager_assigned and out.office ~= nil
        and out.office.table_id ~= nil and out.office.chair_id ~= nil
        and #out.issues == 0
    return out
end

M["nobles.vacate"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local code, e1 = util.str(args.position or args.position_code, 'position', { minlen = 1 })
    if not code then return nil, e1 end
    code = code:upper()
    local e = util.fort_entity()
    if not e then return nil, 'cannot find fortress entity' end
    local defs, _ = position_defs(e)
    local def = defs[code]
    if not def then return nil, 'unknown position: ' .. code end
    local a = nil
    if args.assignment_id ~= nil then
        local aid, ae = util.integer(args.assignment_id, 'assignment_id', { min = 0 })
        if not aid then return nil, ae end
        a = find_assignment(e, aid)
        if a and a.position_id ~= def.id then a = nil end
    else
        for i = 0, #e.positions.assignments - 1 do
            local cand = e.positions.assignments[i]
            if cand and cand.position_id == def.id and cand.histfig ~= -1 then a = cand; break end
        end
    end
    if not a then return nil, 'no filled assignment for ' .. code end
    local hf_id = a.histfig
    local hf = hf_id >= 0 and df.historical_figure.find(hf_id) or nil
    if hf then
        for i = #hf.entity_links - 1, 0, -1 do
            local link = hf.entity_links[i]
            if df.histfig_entity_link_positionst:is_instance(link)
                and link.entity_id == e.id and link.assignment_id == a.id
            then
                hf.entity_links:erase(i)
                link:delete()
            end
        end
    end
    a.histfig = -1
    a.histfig2 = -1
    remove_responsibilities(e, def, a)
    e.flags.evaluate_position_profile_activity = true
    local world = df.global.world
    world.flags.an_entity_has_evaluate_position_profile_activity = true
    return { vacated = true, position = code, assignment_id = a.id, former_holder = hf_name(hf_id) }
end

-- Room levels as the game names them, from the value each one starts at.
local LEVELS = { 1, 100, 250, 500, 1000, 1500, 2500, 10000 }
local ROOMS = {
    { key = 'office', zone = 'ZONE_OFFICE', required = 'required_office', names = { 'Meager Study', 'Modest Study',
        'Study', 'Decent Study', 'Splendid Study', 'Throne Room', 'Opulent Throne Room', 'Royal Throne Room' } },
    { key = 'bedroom', zone = 'ZONE_BEDROOM', required = 'required_bedroom', names = { 'Meager Quarters',
        'Modest Quarters', 'Quarters', 'Decent Quarters', 'Fine Quarters', 'Great Bedroom', 'Grand Bedroom',
        'Royal Bedroom' } },
    { key = 'dining', zone = 'ZONE_DINING_HALL', required = 'required_dining', names = { 'Meager Dining Room',
        'Modest Dining Room', 'Dining Room', 'Decent Dining Room', 'Fine Dining Room', 'Great Dining Room',
        'Grand Dining Room', 'Royal Dining Room' } },
    { key = 'tomb', zone = 'ZONE_TOMB', required = 'required_tomb', names = { 'Grave', "Servant's Burial Chamber",
        'Burial Chamber', 'Tomb', 'Fine Tomb', 'Mausoleum', 'Grand Mausoleum', 'Royal Mausoleum' } },
}

local function level(room, value)
    local name = 'none'
    for i, at in ipairs(LEVELS) do
        if value >= at then name = room.names[i] end
    end
    return name
end

local function thing(item_type, item_subtype, mat_type, mat_index)
    local words = {}
    local mi = mat_type >= 0 and dfhack.matinfo.decode(mat_type, mat_index)
    if mi then words[#words + 1] = mi:toString() end
    if item_type >= 0 then
        local def = item_subtype >= 0 and dfhack.items.getSubtypeDef(item_type, item_subtype)
        words[#words + 1] = def and def.name or (df.item_type[item_type] or '?'):lower()
    end
    return util.utf8(table.concat(words, ' '))
end

M._thing = thing

local TITLES = { BARON = true, COUNT = true, DUKE = true }

-- A fort's baron, count or duke is a post of the parent civilization, not of the
-- fort, so it is missing from the fort's own assignments.
function M._land_holders()
    local out = {}
    local civ = df.historical_entity.find(df.global.plotinfo.civ_id)
    if not civ then return out end
    local _, defs = position_defs(civ)
    for _, a in ipairs(civ.positions.assignments) do
        local def = defs[a.position_id]
        local u = def and TITLES[def.code] and a.histfig ~= -1 and unit_for_hf(a.histfig)
        if u then out[#out + 1] = { civ = civ, a = a, def = def, unit = u } end
    end
    return out
end

-- The title that makes this unit too important to risk as a soldier, if any.
function M._noble_title(u)
    for _, row in ipairs(M._land_holders()) do
        if row.unit.id == u.id then return row.def.code end
    end
    for _, p in ipairs(dfhack.units.getNoblePositions(u) or {}) do
        if p.position.code == 'MAYOR' then return 'MAYOR' end
    end
end

-- the game counts these timers once every 10 ticks
local function days_left(o) return math.max(0, math.floor((o.timeout_limit - o.timeout_counter) * 10 / 1200)) end

-- What nobles have ordered or want, and the rooms their positions call for.
function M._demands()
    local out = { mandates = {}, demands = {}, rooms = {} }
    for _, m in ipairs(df.global.world.mandates.all) do
        local kind = tostring(df.mandate_type[m.mode] or m.mode)
        out.mandates[#out.mandates + 1] = { kind = kind, who = m.unit and util.unit_name(m.unit) or nil,
            item = thing(m.item_type, m.item_subtype, m.mat_type, m.mat_index),
            amount = m.amount_total, remaining = m.amount_remaining, days_left = days_left(m) }
    end
    for _, u in ipairs(dfhack.units.getCitizens()) do
        for _, d in ipairs(u.status.demands) do
            out.demands[#out.demands + 1] = { who = util.unit_name(u), unit_id = u.id,
                item = thing(d.item_type, d.item_subtype, d.mat_type, d.mat_index), days_left = days_left(d) }
        end
    end
    local e = util.fort_entity()
    if not e then return out end
    local defs, posts = {}, {}
    for _, def in ipairs(e.positions.own) do defs[def.id] = def end
    for _, a in ipairs(e.positions.assignments) do
        posts[#posts + 1] = { def = defs[a.position_id], unit = a.histfig ~= -1 and unit_for_hf(a.histfig) }
    end
    for _, row in ipairs(M._land_holders()) do posts[#posts + 1] = row end
    for _, post in ipairs(posts) do
        local def, u = post.def, post.unit
        if def and u then
            for _, room in ipairs(ROOMS) do
                local need = def[room.required]
                if need > 0 then
                    local owned = false
                    for _, z in ipairs(df.global.world.buildings.other[room.zone]) do
                        owned = owned or z.assigned_unit_id == u.id
                    end
                    out.rooms[#out.rooms + 1] = { who = util.unit_name(u), unit_id = u.id, position = def.code,
                        room = room.key, needs = level(room, need), needs_value = need, has_one = owned }
                end
            end
        end
    end
    return out
end

M['nobles.demands'] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    return M._demands()
end

-- Furniture ordered into this unit's rooms of one kind, still to be built.
local function pending_in(zone_kind, unit_id)
    local out = {}
    for _, z in ipairs(df.global.world.buildings.other[zone_kind]) do
        if z.assigned_unit_id == unit_id then
            for _, b in ipairs(df.global.world.buildings.all) do
                if b.z == z.z and b:getBuildStage() < b:getMaxBuildStage()
                        and dfhack.buildings.containsTile(z, b.centerx, b.centery) then
                    out[#out + 1] = tostring(df.building_type[b:getType()])
                end
            end
        end
    end
    return #out > 0 and out or nil
end

-- The unit's Rooms tab, where the game works out how good each room is.
M['nobles.room_sheet_ui'] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local uid, e = util.integer(args.unit_id, 'unit_id', { min = 0 }); if not uid then return nil, e end
    local u = df.unit.find(uid)
    if not (u and dfhack.units.isCitizen(u)) then return nil, 'no citizen with id ' .. uid end
    local v = df.global.game.main_interface.view_sheets
    v.open = true
    v.active_sheet = df.view_sheet_type.UNIT
    v.active_id = uid
    v.viewing_unid:resize(0)
    v.viewing_unid:insert('#', uid)
    v.active_sub_tab = 4
    return { opened = uid }
end

M['nobles.room_sheet_read_ui'] = function(args, ctx)
    local v = df.global.game.main_interface.view_sheets
    if not (v.open and v.active_sub_tab == 4) then return nil, 'the Rooms tab is not open (use nobles.rooms_ui)' end
    local u = df.unit.find(v.active_id)
    local rooms = {}
    for i, room in ipairs(ROOMS) do
        rooms[#rooms + 1] = { room = room.key, has = level(room, v.curroom[i - 1]),
            needs = level(room, v.reqroom[i - 1]), enough = v.curroom[i - 1] >= v.reqroom[i - 1],
            value = v.curroom[i - 1], needs_value = v.reqroom[i - 1], pending = pending_in(room.zone, v.active_id) }
    end
    v.open = false
    return { unit_id = v.active_id, who = u and util.unit_name(u) or nil, rooms = rooms }
end

M._meta = {
    ['nobles.demands'] = { read = true, description = 'Mandates, item demands and the rooms positions require; levels of rooms: nobles.rooms_ui unit_id=N', params = {} },
    ['nobles.room_sheet_ui'] = { read = false, description = 'Open a citizen Rooms tab (nobles.rooms_ui does this, reads it and closes it)', params = { 'unit_id' } },
    ['nobles.room_sheet_read_ui'] = { read = false, description = 'Read the open Rooms tab and close it (part of nobles.rooms_ui)', params = {} },
    ["nobles.list"] = { read = true, description = "List entity positions/assignments and holders", params = { "vacant_only" } },
    ["nobles.assign"] = { read = false, description = "Appoint a citizen to a noble/administrator position (e.g. MANAGER, BOOKKEEPER, BROKER)", params = { "position", "unit_id", "position_code" } },
    ["nobles.vacate"] = { read = false, description = "Vacate a noble/administrator position", params = { "position", "assignment_id", "position_code" } },
    ["nobles.manager_status"] = { read = true, description = "Preflight manager readiness: assignment, office zone, table+chair, reachability, cooldown and order validation counts" },
}

return M
