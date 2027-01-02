-- Squads, uniforms, ammunition and orders.
-- A squad has ten positions; a position holds a historical figure (not a unit) and
-- what that soldier should wear: a list of specs for each body slot.
local util = require('dfctl.util')
local utils = require('utils')
local M = {}

local function squad_name(s)
    local nick = nil
    pcall(function() nick = s.name.nickname end)
    if nick and nick ~= '' then return util.utf8(nick) end
    local ok, n = pcall(dfhack.military.getSquadName, s.id)
    if ok and n and n ~= '' then return util.utf8(n) end
    return nil
end

local UNIFORM_CATEGORIES = { [0] = 'armor', [1] = 'helm', [2] = 'pants', [3] = 'gloves', [4] = 'shoes', [5] = 'shield', [6] = 'weapon' }

local function uniform_summary(pos)
    local out = { slots = {}, assigned_items = {} }
    if not pos or not pos.equipment then return out end
    pcall(function()
        local eq = pos.equipment
        for k = 0, #eq.uniform - 1 do
            local specs = {}
            for m = 0, #eq.uniform[k] - 1 do
                local sp = eq.uniform[k][m]
                local assigned = {}
                for z = 0, #sp.assigned - 1 do assigned[#assigned + 1] = sp.assigned[z] end
                specs[#specs + 1] = {
                    item_type = tostring(df.item_type[sp.item_type] or sp.item_type),
                    item_subtype = sp.item_subtype,
                    material_class = sp.material_class,
                    mat_type = sp.mattype,
                    mat_index = sp.matindex,
                    indiv_choice = { any = sp.indiv_choice.any == true, melee = sp.indiv_choice.melee == true, ranged = sp.indiv_choice.ranged == true },
                    assigned = assigned,
                }
            end
            if #specs > 0 then
                out.slots[#out.slots + 1] = { slot = k, category = UNIFORM_CATEGORIES[k] or tostring(k), specs = specs }
            end
        end
        for i = 0, #eq.assigned_items - 1 do out.assigned_items[#out.assigned_items + 1] = eq.assigned_items[i] end
    end)
    return out
end

local function squad_members(s)
    local members = {}
    for _, u in ipairs(dfhack.units.getCitizens()) do
        if u.military and u.military.squad_id == s.id then
            local member = { unit_id = u.id, name = util.unit_name(u), squad_pos = u.military.squad_position }
            pcall(function()
                local pos = s.positions[u.military.squad_position]
                member.uniform = uniform_summary(pos)
            end)
            members[#members + 1] = member
        end
    end
    table.sort(members, function(a, b) return (a.squad_pos or 0) < (b.squad_pos or 0) end)
    return members
end

-- Squad equipment invariants. The game holds the same fact in several places and
-- repairs none of them, so every change here has to keep all of these true:
--   1. plotinfo.equipment.items_assigned[TYPE] and items_unassigned[TYPE] are
--      vectors of item ids (plain numbers, not items), sorted ascending. Keep
--      them sorted: the game appears to search them that way.
--   2. An id a squad position holds is in items_assigned, not items_unassigned.
--      Otherwise the game takes it for free and gives it to a second soldier.
--   3. An id is held by at most one position, across all squads.
--   4. pos.equipment.assigned_items is the sorted ids of that position's
--      uniform[slot][n].assigned.
--   5. A vacant position holds no ids. Its uniform specs may stay.
-- So release a position before dropping its specs: afterwards nothing says what
-- it held. No pcall around these writes; a silent failure here broke rule 2.
local function record(id, assigned)
    local item = df.item.find(id)
    if not item then return end
    local kind = df.item_type[item:getType()]
    local lists = df.global.plotinfo.equipment
    local into, from = lists.items_assigned[kind], lists.items_unassigned[kind]
    if not assigned then into, from = from, into end
    utils.insert_sorted(into, id)
    utils.erase_sorted(from, id)
end

-- Take back everything a squad position holds; its uniform stays.
local function release_position(pos)
    local eq = pos.equipment
    local ids = {}
    for k = 0, #eq.uniform - 1 do
        for _, spec in ipairs(eq.uniform[k]) do
            for _, id in ipairs(spec.assigned) do ids[#ids + 1] = id end
            spec.assigned:resize(0)
        end
    end
    for _, id in ipairs(eq.assigned_items) do ids[#ids + 1] = id end
    eq.assigned_items:resize(0)
    for _, id in ipairs(ids) do record(id, false) end
end

local function weapon_subtype_choices()
    local out = {}
    local w = df.global.world.raws.itemdefs.weapons
    for i = 0, #w - 1 do out[#out + 1] = tostring(w[i].subtype) .. '=' .. tostring(w[i].name) end
    return table.concat(out, ', ')
end

local function resolve_weapon_subtype(val)
    local w = df.global.world.raws.itemdefs.weapons
    if type(val) == 'number' then
        if val == math.floor(val) and val >= 0 then
            for i = 0, #w - 1 do if w[i].subtype == val then return val end end
        end
        return nil, 'unknown weapon_subtype ' .. tostring(val) .. '; choices: ' .. weapon_subtype_choices()
    end
    if type(val) ~= 'string' then return nil, 'weapon_subtype must be a weapon name or number' end
    local want = val:lower():gsub('_', ' '):gsub('%-', ' '):gsub('%s+', ' '):gsub('^%s+', ''):gsub('%s+$', '')
    for i = 0, #w - 1 do
        local nm = tostring(w[i].name):lower():gsub('_', ' ')
        if nm == want then return w[i].subtype end
    end
    return nil, 'unknown weapon_subtype "' .. tostring(val) .. '"; choices: ' .. weapon_subtype_choices()
end

local function find_template(ent, args)
    local function names()
        local out = {}
        for i = 0, #ent.uniforms - 1 do out[#out + 1] = ent.uniforms[i].id .. '=' .. tostring(ent.uniforms[i].name) end
        return table.concat(out, ', ')
    end
    if args.template_id ~= nil then
        local tid, te = util.integer(args.template_id, 'template_id', { min = 0 })
        if not tid then return nil, te end
        for i = 0, #ent.uniforms - 1 do
            if ent.uniforms[i].id == tid then return ent.uniforms[i] end
        end
        return nil, 'no uniform template with id ' .. tid .. '; available: ' .. names()
    end
    local name, ne = util.str(args.template, 'template', { minlen = 1, maxlen = 80 })
    if not name then return nil, ne end
    local want = name:lower()
    for i = 0, #ent.uniforms - 1 do
        if tostring(ent.uniforms[i].name or ''):lower() == want then return ent.uniforms[i] end
    end
    return nil, 'no uniform template named "' .. name .. '"; available: ' .. names()
end

local ROUTINE_NAMES = {
    [0] = 'Off Duty',
    [1] = 'Staggered Training',
    [2] = 'Constant Training',
    [3] = 'Ready',
}
local ROUTINE_ALIASES = {
    off_duty = 0, off = 0, ['off duty'] = 0,
    staggered = 1, staggered_training = 1, ['staggered training'] = 1,
    constant = 2, constant_training = 2, train = 2, training = 2, ['constant training'] = 2,
    ready = 3,
}

local function barracks_list(s)
    local out = {}
    pcall(function()
        for i = 0, #s.rooms - 1 do
            local r = s.rooms[i]
            if r then
                out[#out + 1] = {
                    building_id = r.building_id,
                    sleep = r.mode.sleep == true,
                    train = r.mode.train == true,
                    indiv_eq = r.mode.indiv_eq == true,
                    squad_eq = r.mode.squad_eq == true,
                }
            end
        end
    end)
    return out
end

-- The squad's standing order, as the squad screen shows it. A squad holds one at a time.
local function order_of(s)
    local o = #s.orders > 0 and s.orders[0]
    if not o then return nil end
    if df.squad_order_movest:is_instance(o) then
        return { type = 'station', pos = { x = o.pos.x, y = o.pos.y, z = o.pos.z } }
    end
    if df.squad_order_kill_listst:is_instance(o) then
        local targets = {}
        for _, id in ipairs(o.units) do
            local u = df.unit.find(id)
            targets[#targets + 1] = { unit_id = id, name = u and util.unit_brief(u).name,
                alive = u ~= nil and dfhack.units.isAlive(u) and not u.flags1.inactive }
        end
        return { type = 'kill', targets = targets }
    end
    return { type = tostring(o._type):match('squad_order_(%w+)st') or 'other' }
end

-- What an ammunition line may be made of, as the squad's ammunition screen offers it.
local AMMO_MATERIALS = { any = -1, wood = df.entity_material_category.Wood,
    bone = df.entity_material_category.Bone, metal = df.entity_material_category.AmmoMetal }

local function ammo_list(specs)
    local out = {}
    for _, a in ipairs(specs) do
        local material = tostring(a.material_class)
        for name, class in pairs(AMMO_MATERIALS) do
            if class == a.material_class then material = name end
        end
        local def = a.item_subtype >= 0 and dfhack.items.getSubtypeDef(a.item_type, a.item_subtype)
        out[#out + 1] = { ammo = def and def.name_plural or tostring(df.item_type[a.item_type]),
            amount = a.amount, material = material, combat = a.flags.use_combat == true,
            training = a.flags.use_training == true, assigned = #a.assigned }
    end
    return out
end

local NO_LEADER = 'the squad has no leader, so it gets no ammunition: nobles.assign its commander or captain'

local function squad_brief(s)
    local members = squad_members(s)
    local r = nil
    pcall(function() r = s.cur_routine_idx end)
    return {
        id = s.id,
        name = squad_name(s),
        entity_id = s.entity_id,
        member_count = #members,
        members = members,
        position_count = (function() local ok, n = pcall(function() return #s.positions end); return ok and n or nil end)(),
        routine_index = r,
        routine = r and (ROUTINE_NAMES[r] or tostring(r)) or nil,
        barracks = barracks_list(s),
        order = order_of(s),
        -- a seat still names a leader who has died or gone
        leader = (function()
            local hf = df.historical_figure.find(s.positions[0].occupant)
            local u = hf and df.unit.find(hf.unit_id)
            return u ~= nil and dfhack.units.isAlive(u)
        end)(),
        ammo = ammo_list(s.ammo.ammunition),
    }
end

local function fort_squads()
    local out = {}
    local gid = df.global.plotinfo.group_id
    for i = 0, #df.global.world.squads.all - 1 do
        local s = df.global.world.squads.all[i]
        if s and s.entity_id == gid then out[#out + 1] = s end
    end
    return out
end

local function find_squad(id)
    for _, s in ipairs(fort_squads()) do
        if s.id == id then return s end
    end
    return nil
end

M["military.squads"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local out = {}
    for _, s in ipairs(fort_squads()) do out[#out + 1] = squad_brief(s) end
    table.sort(out, function(a, b) return a.id < b.id end)
    return { count = #out, squads = out,
        hunter_ammo = ammo_list(df.global.plotinfo.equipment.hunter_ammunition) }
end

M["military.squad_create"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local e = util.fort_entity()
    if not e then return nil, 'cannot find fortress entity' end
    if args.name ~= nil then
        local e2
        args.name, e2 = util.str(args.name, 'name', { minlen = 1, maxlen = 40 })
        if not args.name then return nil, e2 end
    end
    -- Find an assignment whose position is a militia command role.
    local candidates = {}
    local positions = {}
    for i = 0, #e.positions.own - 1 do
        local p = e.positions.own[i]
        if p then positions[p.id] = p end
    end
    for i = 0, #e.positions.assignments - 1 do
        local a = e.positions.assignments[i]
        local p = a and positions[a.position_id]
        if a and p and p.code and tostring(p.code):match('^MILITIA_') then
            candidates[#candidates + 1] = { id = a.id, code = tostring(p.code), squad_id = a.squad_id }
        end
    end
    table.sort(candidates, function(a, b)
        local pa = a.code == 'MILITIA_CAPTAIN' and 0 or 1
        local pb = b.code == 'MILITIA_CAPTAIN' and 0 or 1
        if pa ~= pb then return pa < pb end
        return a.id < b.id
    end)
    if #candidates == 0 then return nil, 'no militia assignment found on this fortress' end
    local last_err
    for _, c in ipairs(candidates) do
        if c.squad_id == nil or c.squad_id < 0 then
            local ok, s = pcall(dfhack.military.makeSquad, c.id)
            if ok and s then
                if args.name then pcall(function() s.name.nickname = args.name end) end
                if not util.seat_leader(s) then ctx.warn(NO_LEADER) end
                return {
                    created = true,
                    id = s.id,
                    squad = squad_brief(s),
                    assignment = { id = c.id, code = c.code },
                }
            end
            last_err = tostring(s)
        end
    end
    return nil, 'could not create a squad from available militia assignments: ' .. tostring(last_err
        or 'none available: every militia post leads a squad already, appoint another with nobles.assign position=MILITIA_CAPTAIN unit_id=UNIT, then retry')
end

M["military.assign"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local uid, e = util.integer(args.unit_id, 'unit_id', { min = 0 }); if not uid then return nil, e end
    local sid; sid, e = util.integer(args.squad_id, 'squad_id', { min = 0 }); if not sid then return nil, e end
    local pos = -1
    if args.squad_pos ~= nil then
        pos, e = util.integer(args.squad_pos, 'squad_pos', { min = -1, max = 9 }); if not pos then return nil, e end
    end
    local u = util.unit_by_id(uid)
    if not u then return nil, 'no unit with id ' .. uid end
    if not dfhack.units.isCitizen(u) then
        return nil, 'unit ' .. uid .. ' is not a citizen' .. (dfhack.units.isResident(u)
            and ' (a resident: listed with citizens, but only citizens can serve)' or '')
    end
    if not dfhack.units.isAlive(u) then return nil, 'unit ' .. uid .. ' is not alive' end
    local title = require('dfctl.ops.nobles')._noble_title(u)
    if title then
        return nil, ('unit %d is the %s: nobles stay out of the military'):format(uid, title:lower())
    end
    local s = find_squad(sid)
    if not s then return nil, 'no fort squad with id ' .. sid end
    if u.military.squad_id ~= -1 and u.military.squad_id ~= sid then
        return nil, ('unit %d is already in squad %d; unassign first'):format(uid, u.military.squad_id)
    end
    util.seat_leader(s)
    if u.military.squad_id == sid then
        return { unit_id = uid, squad_id = sid, squad_pos = u.military.squad_position, added = true }
    end
    if pos == -1 then
        -- addToSquad(-1) picks the first open slot, but refuses to fill the
        -- leader slot (0). Choose an open non-leader slot explicitly.
        pos = nil
        for i = 1, #s.positions - 1 do
            if s.positions[i] and s.positions[i].occupant == -1 then pos = i; break end
        end
        if not pos then return nil, 'squad has no open non-leader position' end
    end
    local ok, res, rerr = pcall(dfhack.military.addToSquad, uid, sid, pos)
    local after = util.unit_by_id(uid)
    local assigned = after and after.military.squad_id == sid
    if not ok or not assigned then
        return nil, 'assign failed: ' .. tostring(rerr or res)
    end
    return { unit_id = uid, squad_id = sid, squad_pos = after.military.squad_position, added = true }
end

M["military.assign_barracks"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local sid, e = util.integer(args.squad_id, 'squad_id', { min = 0 }); if not sid then return nil, e end
    local s = find_squad(sid)
    if not s then return nil, 'no fort squad with id ' .. sid end
    local bid, be = util.integer(args.building_id or args.zone_id, 'building_id', { min = 0 })
    if not bid then return nil, be end
    local zone = nil
    for i = 0, #df.global.world.buildings.all - 1 do
        local b = df.global.world.buildings.all[i]
        if b and b.id == bid then zone = b; break end
    end
    if not zone then return nil, 'no building with id ' .. bid end
    if zone:getType() ~= df.building_type.Civzone or (zone:getSubtype() ~= df.civzone_type.Barracks
            and zone:getSubtype() ~= df.civzone_type.ArcheryRange) then
        return nil, 'building ' .. bid .. ' is not a Barracks or ArcheryRange zone'
    end
    local function optbool(key, default)
        if args[key] == nil then return default end
        local v = util.bool(args[key], nil)
        if v == nil then return nil, key .. ' must be boolean' end
        return v
    end
    local sleep, e1 = optbool('sleep', false); if sleep == nil then return nil, e1 end
    local train, e2 = optbool('train', true); if train == nil then return nil, e2 end
    local indiv_eq, e3 = optbool('indiv_eq', false); if indiv_eq == nil then return nil, e3 end
    local squad_eq, e4 = optbool('squad_eq', false); if squad_eq == nil then return nil, e4 end
    local flags = df.squad_use_flags:new()
    flags.sleep = sleep
    flags.train = train
    flags.indiv_eq = indiv_eq
    flags.squad_eq = squad_eq
    local ok, err = pcall(dfhack.military.updateRoomAssignments, sid, bid, flags)
    df.delete(flags)
    if not ok then return nil, 'assign barracks failed: ' .. tostring(err) end
    local entry = nil
    for _, br in ipairs(barracks_list(s)) do
        if br.building_id == bid then entry = br; break end
    end
    return {
        squad_id = sid, building_id = bid, zone_name = util.utf8(tostring(zone.name or '')),
        assigned = entry ~= nil, barracks = barracks_list(s),
    }
end

M["military.set_routine"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local sid, e = util.integer(args.squad_id, 'squad_id', { min = 0 }); if not sid then return nil, e end
    local s = find_squad(sid)
    if not s then return nil, 'no fort squad with id ' .. sid end
    if args.routine == nil then return nil, 'routine is required (off_duty, staggered_training, constant_training, ready, or index 0-3)' end
    local idx = nil
    if type(args.routine) == 'number' then idx = args.routine
    elseif type(args.routine) == 'string' then
        local key = args.routine:lower():gsub('%-', '_'):gsub('%s+', '_')
        idx = ROUTINE_ALIASES[key] or tonumber(args.routine)
    end
    if type(idx) ~= 'number' or idx ~= math.floor(idx) then return nil, 'unknown routine: ' .. tostring(args.routine) end
    local maxr = 3
    pcall(function() maxr = #s.schedule.routine - 1 end)
    if idx < 0 or idx > maxr then return nil, ('routine index out of range 0-%d'):format(maxr) end
    local before = s.cur_routine_idx
    s.cur_routine_idx = idx
    local after = nil
    pcall(function() after = s.cur_routine_idx end)
    return {
        squad_id = sid, before_index = before, after_index = after,
        routine = ROUTINE_NAMES[after] or tostring(after),
        changed = after ~= before,
    }
end

M["military.unassign"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local uid, e = util.integer(args.unit_id, 'unit_id', { min = 0 }); if not uid then return nil, e end
    local u = util.unit_by_id(uid)
    if not u then return nil, 'no unit with id ' .. uid end
    local prev = u.military.squad_id
    if prev == -1 or prev == nil then return { unit_id = uid, removed = false, note = 'unit was not in a squad' } end
    local s, index = find_squad(prev), u.military.squad_position
    local ok, res = pcall(dfhack.military.removeFromSquad, uid)
    if ok and s and index >= 0 then release_position(s.positions[index]) end
    local after = util.unit_by_id(uid)
    if not ok then return nil, 'unassign failed: ' .. tostring(res) end
    return { unit_id = uid, previous_squad_id = prev, removed = after and (after.military.squad_id == -1), squad_id = after and after.military.squad_id or nil }
end


-- What the squad screen raises after a change. Without the squad's own flags
-- (under `ammo`, though they cover all gear) the game never hands anything out.
local function request_equip(s)
    for _, flags in ipairs({ s.ammo.update, df.global.plotinfo.equipment.update }) do
        for _, k in ipairs({ 'weapon', 'armor', 'shoes', 'shield', 'helm', 'gloves',
                             'ammo', 'pants', 'backpack', 'quiver', 'flask' }) do
            flags[k] = true
        end
    end
end

M["military.set_ammo"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local sid, e = util.integer(args.squad_id, 'squad_id', { min = 0 }); if not sid then return nil, e end
    local s = find_squad(sid)
    if not s then return nil, 'no fort squad with id ' .. sid end
    local clear, ce = util.bool_arg(args.clear, 'clear', false); if clear == nil then return nil, ce end
    local add, ae = util.bool_arg(args.add, 'add', false); if add == nil then return nil, ae end
    local combat, be = util.bool_arg(args.combat, 'combat', true); if combat == nil then return nil, be end
    local training, te = util.bool_arg(args.training, 'training', true); if training == nil then return nil, te end
    local amount, class
    if not clear then
        amount, e = util.integer(args.amount or 100, 'amount', { min = 1, max = 5000 })
        if not amount then return nil, e end
        class = AMMO_MATERIALS[tostring(args.material or 'any'):lower()]
        if not class then return nil, 'material must be any, wood, bone or metal' end
        if not combat and not training then return nil, 'ammunition for neither combat nor training is never used' end
    end
    local list = s.ammo.ammunition
    if not add then
        for i = #list - 1, 0, -1 do
            local old = list[i]
            list:erase(i)
            old:delete()
        end
    end
    if not clear then
        local civ = df.historical_entity.find(df.global.plotinfo.civ_id)
        local spec = df.squad_ammo_spec:new()
        spec.item_type = df.item_type.AMMO
        spec.item_subtype = civ.resources.ammo_type[0]
        spec.material_class, spec.mattype, spec.matindex = class, -1, -1
        spec.amount = amount
        spec.flags.use_combat, spec.flags.use_training = combat, training
        list:insert('#', spec)
    end
    if not util.seat_leader(s) then ctx.warn(NO_LEADER) end
    request_equip(s)
    return { squad_id = sid, ammo = ammo_list(list) }
end

-- A uniform slot names what it takes by material_class (a kind of material, from
-- df.entity_material_category) or by mattype/matindex (one material); -1 is unset.
-- The names below are what set_uniform takes; each maps to the class it writes and
-- the material flag an item must have to fit it.
local MATERIALS = {
    wood = { class = 'Wood', flag = 'WOOD' },
    leather = { class = 'Leather', flag = 'LEATHER' },
    metal = { class = 'Armor', flag = 'IS_METAL' },
    bone = { class = 'Bone', flag = 'BONE' },
    shell = { class = 'Shell', flag = 'SHELL' },
}
local SHIELDS = { [df.item_type.SHIELD] = true }
local ARMOR = { [df.item_type.ARMOR] = true, [df.item_type.HELM] = true, [df.item_type.GLOVES] = true,
    [df.item_type.PANTS] = true, [df.item_type.SHOES] = true }

-- Whether a dwarf would accept this item for this slot, as far as material goes.
-- The game takes a mismatched assignment without a word, then cancels the pickup.
local function material_fits(spec, item)
    if spec.mattype >= 0 then
        return item:getMaterial() == spec.mattype
            and (spec.matindex < 0 or item:getMaterialIndex() == spec.matindex)
    end
    local class = spec.material_class >= 0 and df.entity_material_category[spec.material_class]
    for name, m in pairs(MATERIALS) do
        if m.class == class then
            local mat = dfhack.matinfo.decode(item)
            return mat ~= nil and mat.material.flags[m.flag] == true, name
        end
    end
    return true   -- a class we don't judge
end

-- shield_material= and armor_material=, as { item types, class number } pairs.
local function material_choices(args)
    local out = {}
    for _, choice in ipairs({ { 'shield_material', SHIELDS }, { 'armor_material', ARMOR } }) do
        local value = args[choice[1]]
        if value ~= nil then
            local name = tostring(value):lower()
            local class = name == 'any' and -1 or MATERIALS[name] and df.entity_material_category[MATERIALS[name].class]
            if not class then return nil, choice[1] .. ' must be any, wood, leather, metal, bone or shell' end
            out[#out + 1] = { types = choice[2], class = class }
        end
    end
    return out
end

-- Give a squad a uniform from one of the fort's templates, or clear it, as the
-- squad equipment screen does. A position's equipment.uniform has one list per body
-- slot; each entry ("spec") names an item type, subtype and material, plus the ids
-- of the actual items assigned to meet it.
M["military.set_uniform"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local sid, e = util.integer(args.squad_id, 'squad_id', { min = 0 }); if not sid then return nil, e end
    local s = find_squad(sid)
    if not s then return nil, 'no fort squad with id ' .. sid end
    local clear, ce = util.bool_arg(args.clear, 'clear', false); if clear == nil then return nil, ce end
    local has_tmpl = args.template ~= nil or args.template_id ~= nil
    local choices, mce = material_choices(args)
    if not choices then return nil, mce end
    if clear and (has_tmpl or #choices > 0) then return nil, 'give clear=true or a template, not both' end
    if not clear and not has_tmpl then return nil, 'template or template_id is required (or clear=true)' end
    local ent = util.fort_entity()
    if not ent then return nil, 'cannot find fortress entity' end
    local tmpl, weapon_subtype = nil, nil
    if not clear then
        local terr
        tmpl, terr = find_template(ent, args)
        if not tmpl then return nil, terr end
        if args.weapon_subtype ~= nil then
            local wst, we = resolve_weapon_subtype(args.weapon_subtype)
            if not wst then return nil, we end
            weapon_subtype = wst
        end
    end
    -- Like the squad screen: dress every position, vacant ones too.
    local positions, occupied = {}, 0
    for i = 0, #s.positions - 1 do
        local pos = s.positions[i]
        local fig = pos.occupant >= 0 and df.historical_figure.find(pos.occupant)
        local u = fig and df.unit.find(fig.unit_id) or nil
        if u then occupied = occupied + 1 end
        -- (a position's occupant is a historical figure id; the unit is found through it)
        positions[#positions + 1] = { pos = pos, unit = u }
    end
    if occupied == 0 then return nil, 'squad has no occupied positions' end
    local updated, cleared, member_ids = 0, 0, {}
    -- all first, so gear that two soldiers were given ends up free
    for _, p in ipairs(positions) do release_position(p.pos) end
    for _, p in ipairs(positions) do
        local eq = p.pos.equipment
        if clear then
            for k = 0, #eq.uniform - 1 do eq.uniform[k]:resize(0) end
            if p.unit then cleared = cleared + 1 end
        else
            for k = 0, #eq.uniform - 1 do eq.uniform[k]:resize(0) end
            for k = 0, #tmpl.uniform_item_types - 1 do
                local types = tmpl.uniform_item_types[k]
                local subs = tmpl.uniform_item_subtypes[k]
                local infos = tmpl.uniform_item_info[k]
                for j = 0, #types - 1 do
                    local info = infos[j]
                    local sp = df.squad_uniform_spec:new()
                    sp.item_type = types[j]
                    sp.item_subtype = subs[j]
                    sp.material_class = info.material_class
                    sp.mattype = info.mattype
                    sp.matindex = info.matindex
                    sp.color = info.item_color
                    sp.indiv_choice.any = info.indiv_choice.any == true
                    sp.indiv_choice.melee = info.indiv_choice.melee == true
                    sp.indiv_choice.ranged = info.indiv_choice.ranged == true
                    if weapon_subtype ~= nil and types[j] == df.item_type.WEAPON then
                        sp.item_type = df.item_type.WEAPON
                        sp.item_subtype = weapon_subtype
                        sp.material_class = -1
                        sp.mattype = -1
                        sp.matindex = -1
                        sp.indiv_choice.any = false
                        sp.indiv_choice.melee = false
                        sp.indiv_choice.ranged = false
                    end
                    for _, choice in ipairs(choices) do
                        if choice.types[sp.item_type] then
                            sp.material_class, sp.mattype, sp.matindex = choice.class, -1, -1
                        end
                    end
                    eq.uniform[k]:insert('#', sp)
                end
            end
            eq.flags.whole = tmpl.flags.whole
            if p.unit then updated = updated + 1 end
        end
        if p.unit then
            p.unit.uniform.pickup_flags.update = true
            member_ids[#member_ids + 1] = p.unit.id
        end
    end
    request_equip(s)
    return {
        squad_id = sid, cleared = cleared, positions_updated = updated,
        template_id = tmpl and tmpl.id or nil,
        template_name = tmpl and tostring(tmpl.name) or nil,
        weapon_subtype = weapon_subtype,
        members = member_ids,
    }
end

-- Assign one particular item to one soldier. It must fit a slot their uniform
-- already has, and no item may be promised to two positions. The soldier then
-- fetches and wears it on their own.
M["military.equip"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local uid, e = util.integer(args.unit_id, 'unit_id', { min = 0 }); if not uid then return nil, e end
    local iid, ie = util.integer(args.item_id, 'item_id', { min = 0 }); if not iid then return nil, ie end
    local replace, rpe = util.bool_arg(args.replace, 'replace', false); if replace == nil then return nil, rpe end
    local u = util.unit_by_id(uid)
    if not u then return nil, 'no unit with id ' .. uid end
    if not dfhack.units.isCitizen(u) then
        return nil, 'unit ' .. uid .. ' is not a citizen' .. (dfhack.units.isResident(u)
            and ' (a resident: listed with citizens, but only citizens can serve)' or '')
    end
    if not dfhack.units.isAlive(u) then return nil, 'unit ' .. uid .. ' is not alive' end
    local sid = u.military and u.military.squad_id or -1
    if sid == nil or sid < 0 then return nil, 'unit ' .. uid .. ' is not in a squad' end
    local s = find_squad(sid)
    if not s then return nil, 'no fort squad with id ' .. tostring(sid) end
    local pos = s.positions[u.military.squad_position]
    if not pos or pos.occupant < 0 then return nil, 'unit ' .. uid .. ' has no squad position' end
    local item = df.item.find(iid)
    if not item then return nil, 'no item with id ' .. iid end
    local itype = item:getType()
    local tname = tostring(df.item_type[itype] or itype)
    local slot = nil
    for k = 0, #pos.equipment.uniform - 1 do
        for m = 0, #pos.equipment.uniform[k] - 1 do
            if pos.equipment.uniform[k][m].item_type == itype then slot = k end
        end
    end
    local desc = dfhack.items.getDescription(item, 0)
    if slot == nil then
        return nil, ('item %d (%s, type %s) has no uniform slot on unit %d; call military.set_uniform first'):format(iid, desc, tname, uid)
    end
    -- a vacated position holds nothing
    for _, s2 in ipairs(fort_squads()) do
        for j = 0, #s2.positions - 1 do
            if s2.positions[j].occupant < 0 then release_position(s2.positions[j]) end
        end
    end
    -- already assigned? same position+slot is idempotent; anywhere else is an error
    for _, s2 in ipairs(fort_squads()) do
        for j = 0, #s2.positions - 1 do
            local p2 = s2.positions[j]
            for k = 0, #p2.equipment.uniform - 1 do
                for m = 0, #p2.equipment.uniform[k] - 1 do
                    local sp = p2.equipment.uniform[k][m]
                    for z = 0, #sp.assigned - 1 do
                        if sp.assigned[z] == iid then
                            if p2 == pos and k == slot then
                                local assigned = {}
                                for q = 0, #sp.assigned - 1 do assigned[#assigned + 1] = sp.assigned[q] end
                                return { equipped = true, already = true, unit_id = uid, item_id = iid, item = desc, slot = slot, category = UNIFORM_CATEGORIES[slot] or tostring(slot), assigned = assigned }
                            end
                            return nil, ('item %d (%s) is already assigned to squad %d position %d'):format(iid, desc, s2.id, j)
                        end
                    end
                end
            end
        end
    end
    if item.flags and item.flags.forbid then return nil, 'item ' .. iid .. ' is forbidden' end
    if item.flags and item.flags.trader then return nil, 'item ' .. iid .. ' belongs to a trader' end
    if item.flags and item.flags.in_job then return nil, 'item ' .. iid .. ' is in a job; wait for it to finish' end
    local held = dfhack.items.getGeneralRef and dfhack.items.getGeneralRef(item, df.general_ref_type.UNIT_HOLDER)
    if held and held.unit_id ~= uid then return nil, 'item ' .. iid .. ' is held by unit ' .. tostring(held.unit_id) end
    local specs = pos.equipment.uniform[slot]
    local isub = nil
    pcall(function() isub = item:getSubtype() end)
    local target = nil
    for m = 0, #specs - 1 do
        local sp = specs[m]
        if sp.item_type == itype then
            if sp.item_subtype < 0 or isub == sp.item_subtype then target = sp; break end
        end
    end
    local fits, wants = true, nil
    if target then fits, wants = material_fits(target, item) end
    if not fits then
        local which = SHIELDS[itype] and 'shield_material' or ARMOR[itype] and 'armor_material'
        return nil, ('item %d (%s) is not what the uniform asks for (%s)%s'):format(iid, desc, wants or 'another material',
            which and ('; military.set_uniform with %s= changes that'):format(which) or '')
    end
    if slot == 6 and target and target.item_subtype < 0 then
        return nil, 'weapon uniform slot accepts any weapon; set a specific weapon with military.set_uniform weapon_subtype=... first'
    end
    if not target then
        local want = specs[0] and specs[0].item_subtype or -1
        return nil, ('item %d (%s, subtype %s) does not match the uniform slot %d spec (item_type=%s, wanted subtype %s)'):format(iid, desc, tostring(isub), slot, tname, tostring(want))
    end
    local removed = {}
    if replace then
        for i = #target.assigned - 1, 0, -1 do removed[#removed + 1] = target.assigned[i]; target.assigned:erase(i) end
        local ins0 = pos.equipment.assigned_items
        for i = #ins0 - 1, 0, -1 do
            for _, oid in ipairs(removed) do
                if ins0[i] == oid then ins0:erase(i); break end
            end
        end
    end
    target.assigned:insert('#', iid)
    utils.insert_sorted(pos.equipment.assigned_items, iid)
    for _, old in ipairs(removed) do record(old, false) end
    record(iid, true)
    request_equip(s)
    u.uniform.pickup_flags.update = true
    local assigned = {}
    for z = 0, #target.assigned - 1 do assigned[#assigned + 1] = target.assigned[z] end
    return { equipped = true, unit_id = uid, item_id = iid, item = desc, slot = slot, category = cat, assigned = assigned, removed = removed }
end

---------------------------------------------------------------- orders

local function clear_orders(s)
    local n = #s.orders
    for i = n - 1, 0, -1 do
        local o = s.orders[i]
        s.orders:erase(i)
        o:delete()
    end
    return n
end

local function commandable(args)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local sid, e = util.integer(args.squad_id, 'squad_id', { min = 0 }); if not sid then return nil, e end
    local s = find_squad(sid)
    if not s then return nil, 'no fort squad with id ' .. sid end
    if #squad_members(s) == 0 then return nil, 'squad ' .. sid .. ' has no members: military.assign first' end
    return s
end

-- Put the order on the squad exactly as the squad screen does, replacing any other.
local function give(s, order)
    order.year, order.year_tick = df.global.cur_year, df.global.cur_year_tick
    clear_orders(s)
    s.orders:insert('#', order)
    return { squad_id = s.id, order = order_of(s) }
end

-- Sending soldiers without weapon or armour to where an enemy can walk wants a second yes.
local function unready(s, pos, args)
    local confirm, ce = util.bool_arg(args.confirm, 'confirm', false)
    if confirm == nil then return ce end
    if confirm or not require('dfctl.ops.secure')._enemy_reaches(pos) then return nil end
    local missing = require('dfctl.ops.attention')._missing_gear
    local names = {}
    for _, u in ipairs(dfhack.units.getCitizens()) do
        local gap = u.military.squad_id == s.id and missing(u)
        if gap then
            local list = table.concat(gap.missing, ', ')
            if list:find('weapon') or list:find('armor') or list:find('armour') then
                names[#names + 1] = gap.name .. ' (no ' .. list .. ')'
            end
        end
    end
    if #names > 0 then
        return 'enemies can walk there and these would fight ill-equipped: ' .. table.concat(names, '; ')
            .. '. Equip them, station behind a raised bridge, or confirm=true'
    end
end

local function warn_water(s, pos, ctx)
    local members = {}
    for _, u in ipairs(dfhack.units.getCitizens()) do
        if u.military.squad_id == s.id then members[#members + 1] = u end
    end
    local why = require('dfctl.ops.secure')._water_way(members, pos)
    if why then ctx.warn('squad ' .. s.id .. ': ' .. why) end
end

M["military.station"] = function(args, ctx)
    local s, e = commandable(args); if not s then return nil, e end
    local pos; pos, e = util.pos(args); if not pos then return nil, e end
    local flags = dfhack.maps.getTileFlags(pos.x, pos.y, pos.z)
    if not flags or flags.hidden then return nil, 'that tile is not revealed' end
    if dfhack.maps.getWalkableGroup(pos) == 0 then return nil, 'nobody can stand on that tile' end
    local why = unready(s, pos, args); if why then return nil, why end
    local order = df.squad_order_movest:new()
    order.pos.x, order.pos.y, order.pos.z, order.point_id = pos.x, pos.y, pos.z, -1
    warn_water(s, pos, ctx)
    return give(s, order)
end

M["military.kill"] = function(args, ctx)
    local s, e = commandable(args); if not s then return nil, e end
    local force, ae = util.bool_arg(args.force, 'force', false)
    if force == nil then return nil, ae end
    local ids = args.unit_ids or { args.unit_id }
    if type(ids) ~= 'table' or #ids == 0 then return nil, 'give unit_id, or unit_ids as a list' end
    local targets = {}
    for _, v in ipairs(ids) do
        local id, ie = util.integer(v, 'unit_id', { min = 0 }); if not id then return nil, ie end
        local u = util.unit_by_id(id)
        -- only what the player could click on the map
        if not u or not dfhack.units.isAlive(u) or u.flags1.inactive or dfhack.units.isHidden(u) then
            return nil, 'no creature in sight with id ' .. id
        end
        if dfhack.units.isCitizen(u) then return nil, ('unit %d is one of your own dwarves'):format(id) end
        if dfhack.units.isAnimal(u) and dfhack.units.isTame(u) and dfhack.units.isFortControlled(u) then
            return nil, ('unit %d is one of the fort\'s own animals: soldiers ignore an order to kill it'):format(id)
        end
        local hostile = dfhack.units.isDanger(u) or (dfhack.units.isAnimal(u) and not dfhack.units.isTame(u))
        if not hostile and not force then
            return nil, ('unit %d (%s) is not hostile or wild: a merchant or visitor, or one of their animals. Killing it can start a war; force=true if you mean it'):format(
                id, util.unit_brief(u).name)
        end
        targets[#targets + 1] = u
    end
    for _, u in ipairs(targets) do
        if dfhack.units.isDanger(u) then
            local why = unready(s, xyz2pos(dfhack.units.getPosition(u)), args)
            if why then return nil, why end
        end
    end
    local order = df.squad_order_kill_listst:new()
    for _, u in ipairs(targets) do
        order.units:insert('#', u.id)
        order.histfigs:insert('#', u.hist_figure_id)
    end
    for _, u in ipairs(targets) do
        if not u.flags1.hidden_in_ambush then warn_water(s, xyz2pos(dfhack.units.getPosition(u)), ctx) end
    end
    order.title = #targets == 1 and ('Kill ' .. dfhack.units.getReadableName(targets[1])) or 'Kill various'
    return give(s, order)
end

M["military.cancel_orders"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local sid, e = util.integer(args.squad_id, 'squad_id', { min = 0 }); if not sid then return nil, e end
    local s = find_squad(sid)
    if not s then return nil, 'no fort squad with id ' .. sid end
    return { squad_id = sid, cancelled = clear_orders(s) }
end

-- Which of two free pieces to hand out: better metal first, then workmanship.
local METAL_RANK = { ADAMANTINE = 6, STEEL = 5, IRON = 3, BRONZE = 3, BISMUTH_BRONZE = 3, COPPER = 2 }

local function rank(item)
    local info = dfhack.matinfo.decode(item)
    local metal = info and info.inorganic and METAL_RANK[info.inorganic.id] or 1
    return metal * 1e9 + item:getQuality() * 1e7 + dfhack.items.getValue(item)
end

-- Nobody's: not forbidden, traded, claimed, worn, built in or promised to a squad.
local function free_gear()
    local promised = {}
    for _, s in ipairs(fort_squads()) do
        for j = 0, #s.positions - 1 do
            if s.positions[j].occupant >= 0 then
                for k = 0, #s.positions[j].equipment.uniform - 1 do
                    for _, spec in ipairs(s.positions[j].equipment.uniform[k]) do
                        for _, id in ipairs(spec.assigned) do promised[id] = true end
                    end
                end
            end
        end
    end
    local pool = {}
    for _, it in ipairs(df.global.world.items.other.IN_PLAY) do
        local f = it.flags
        if not (promised[it.id] or f.forbid or f.dump or f.trader or f.in_job or f.owned or f.in_building
                or f.construction or f.removed or f.garbage_collect or f.hostile or f.on_fire or f.rotten)
                and not dfhack.items.getHolderUnit(it) then
            local x, y, z = dfhack.items.getPosition(it)
            if x and dfhack.maps.isTileVisible(x, y, z) and util.reachable_from_fort({ x = x, y = y, z = z }) then
                local t = it:getType()
                pool[t] = pool[t] or {}
                table.insert(pool[t], it)
            end
        end
    end
    for _, list in pairs(pool) do table.sort(list, function(a, b) return rank(a) > rank(b) end) end
    return pool
end

-- Each soldier's empty uniform places, and the best free item for each. No item twice.
local MAKE_JOB = { [df.item_type.WEAPON] = 'MakeWeapon', [df.item_type.ARMOR] = 'MakeArmor',
    [df.item_type.HELM] = 'MakeHelm', [df.item_type.SHOES] = 'MakeShoes', [df.item_type.GLOVES] = 'MakeGloves',
    [df.item_type.PANTS] = 'MakePants', [df.item_type.SHIELD] = 'MakeShield' }

-- Steel while the fort has any bar of it to hand, otherwise iron.
local function forge_metal()
    for _, b in ipairs(df.global.world.items.other.BAR) do
        local mi = not (b.flags.forbid or b.flags.trader or b.flags.dump or b.flags.garbage_collect)
            and dfhack.matinfo.decode(b)
        if mi and mi:getToken() == 'INORGANIC:STEEL' then return 'INORGANIC:STEEL' end
    end
    return 'INORGANIC:IRON'
end

local USUAL = { [df.item_type.ARMOR] = 'ITEM_ARMOR_BREASTPLATE', [df.item_type.HELM] = 'ITEM_HELM_HELM',
    [df.item_type.SHOES] = 'ITEM_SHOES_BOOTS', [df.item_type.GLOVES] = 'ITEM_GLOVES_GAUNTLETS',
    [df.item_type.PANTS] = 'ITEM_PANTS_GREAVES', [df.item_type.SHIELD] = 'ITEM_SHIELD_SHIELD' }

local function gear_plan(only_squad)
    local pool, taken, soldiers = free_gear(), {}, {}
    local missing = require('dfctl.ops.attention')._missing_gear
    for _, s in ipairs(fort_squads()) do
        if not only_squad or s.id == only_squad then
            for _, member in ipairs(squad_members(s)) do
                local u = df.unit.find(member.unit_id)
                local pos = s.positions[u.military.squad_position]
                local row = { unit_id = u.id, name = member.name, squad_id = s.id,
                    not_wearing = (missing(u) or {}).missing, picks = {}, no_free_item = {}, to_make = {} }
                for k = 0, #pos.equipment.uniform - 1 do
                    for _, spec in ipairs(pos.equipment.uniform[k]) do
                        if #spec.assigned == 0 then
                            local slot = UNIFORM_CATEGORIES[k] or tostring(k)
                            local found
                            if spec.item_type == df.item_type.WEAPON and spec.item_subtype < 0 then
                                slot = slot .. ' (no weapon type set: military.set_uniform weapon_subtype=)'
                            else
                                for _, it in ipairs(pool[spec.item_type] or {}) do
                                    if not taken[it.id] and (spec.item_subtype < 0 or it:getSubtype() == spec.item_subtype)
                                            and material_fits(spec, it) then
                                        found = it
                                        break
                                    end
                                end
                            end
                            if found then
                                taken[found.id] = true
                                row.picks[#row.picks + 1] = { item_id = found.id, slot = slot,
                                    item = util.utf8(dfhack.items.getDescription(found, 0, true)) }
                            else
                                row.no_free_item[#row.no_free_item + 1] = slot
                                local job = MAKE_JOB[spec.item_type]
                                local class = spec.material_class >= 0 and df.entity_material_category[spec.material_class]
                                -- a slot open to any piece gets the usual one, unless it asks for leather and the like
                                local piece = job and spec.item_subtype >= 0
                                    and dfhack.items.getSubtypeDef(spec.item_type, spec.item_subtype).id
                                    or spec.mattype < 0 and (not class or class == 'None' or class == 'Armor') and USUAL[spec.item_type]
                                if job and piece then row.to_make[#row.to_make + 1] = job .. ' item_subtype=' .. piece end
                            end
                        end
                    end
                end
                if #row.picks > 0 or #row.no_free_item > 0 or row.not_wearing then soldiers[#soldiers + 1] = row end
            end
        end
    end
    return soldiers
end

local function wanted_squad(args)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    if args.squad_id == nil then return false end
    local sid, e = util.integer(args.squad_id, 'squad_id', { min = 0 }); if not sid then return nil, e end
    if not find_squad(sid) then return nil, 'no fort squad with id ' .. sid end
    return sid
end

M["military.gear_report"] = function(args, ctx)
    local sid, e = wanted_squad(args); if sid == nil then return nil, e end
    local soldiers = gear_plan(sid or nil)
    return { soldiers = soldiers, count = #soldiers }
end

M["military.auto_equip"] = function(args, ctx)
    local sid, e = wanted_squad(args); if sid == nil then return nil, e end
    local given, failed, short, make = 0, {}, {}, {}
    for _, row in ipairs(gear_plan(sid or nil)) do
        for _, pick in ipairs(row.picks) do
            local r, why = M['military.equip']({ unit_id = row.unit_id, item_id = pick.item_id }, ctx)
            if r then given = given + 1 else failed[#failed + 1] = row.name .. ': ' .. why end
        end
        for _, slot in ipairs(row.no_free_item) do short[slot] = (short[slot] or 0) + 1 end
        for _, job in ipairs(row.to_make) do make[job] = (make[job] or 0) + 1 end
    end
    local orders, metal = {}, forge_metal()
    for job, n in pairs(make) do orders[#orders + 1] = ('workorder.add job=%s amount_total=%d material=%s'):format(job, n, metal) end
    -- weapons come first: they have the first claim on steel
    table.sort(orders, function(a, b)
        local wa, wb = a:find('MakeWeapon', 1, true) ~= nil, b:find('MakeWeapon', 1, true) ~= nil
        if wa ~= wb then return wa end
        return a < b
    end)
    return { assigned = given, failed = failed, still_without = short, suggested_orders = orders }
end

M._meta = {
    ["military.gear_report"] = { read = true, description = "Which soldiers lack gear: what each is not wearing, empty uniform places and the best free item for each (squad_id= for one squad)", params = { "squad_id" } },
    ["military.auto_equip"] = { read = false, description = "Fill every empty uniform place with the best free matching item (better metal first). Takes nothing another soldier holds or is promised. squad_id= for one squad", params = { "squad_id" } },
    ["military.set_ammo"] = { read = false, description = "Set the ammunition a squad carries, like its ammunition screen: replaces the list (add=true appends a line, clear=true empties it). Marksdwarves need this and a crossbow uniform", params = { "squad_id", "amount=100", "material=any|wood|bone|metal", "combat=true", "training=true", "add=false", "clear=false" } },
    ["military.station"] = { read = false, description = "Order a squad to a tile and hold it there, until cancelled (replaces its order)", params = { "squad_id", "x", "y", "z", "confirm=false (ill-equipped soldiers where enemies can walk)" } },
    ["military.kill"] = { read = false, description = "Order a squad to kill creatures you can see (replaces its order)", params = { "squad_id", "unit_id or unit_ids", "force=false (needed for non-hostiles)", "confirm=false (ill-equipped soldiers)" } },
    ["military.cancel_orders"] = { read = false, description = "Cancel a squad's station or kill order", params = { "squad_id" } },
    ["military.squads"] = { read = true, description = "List fort squads and members" },
    ["military.squad_create"] = { read = false, description = "Create a squad from an available militia assignment", params = { "name" } },
    ["military.assign"] = { read = false, description = "Assign a unit to a squad", params = { "unit_id", "squad_id", "squad_pos" } },
    ["military.unassign"] = { read = false, description = "Remove a unit from its squad", params = { "unit_id" } },
    ["military.assign_barracks"] = { read = false, description = "Assign a squad to a Barracks zone via DFHack updateRoomAssignments, with sleep/train/indiv_eq/squad_eq flags", params = { "squad_id", "building_id", "sleep=false", "train=true", "indiv_eq=false", "squad_eq=false", "zone_id" } },
    ["military.set_routine"] = { read = false, description = "Set a squad's active routine index: 0 Off Duty, 1 Staggered Training, 2 Constant Training, 3 Ready (aliases accepted)", params = { "squad_id", "routine" } },
    ["military.set_uniform"] = { read = false, description = "Assign an entity uniform template to every occupied position of a squad (copying its per-slot specs and triggering equipment update), optionally locking the weapon slot to one weapon type by name or subtype; clear=true empties the squad uniform. shield_material= and armor_material= (any, wood, leather, metal, bone, shell) override what the template asks for, e.g. wooden shields: lightest, and they block as well. Use military.equip to issue specific items.", params = { "squad_id", "template", "template_id", "weapon_subtype", "shield_material", "armor_material", "clear=false" } },
    ["military.equip"] = { read = false, description = "Assign a specific owned item to a squad member's uniform slot (player-equivalent uniform item assignment); validates the squad uniform spec, item type/subtype, and that the item is not forbidden/trader/in a job/held elsewhere. replace=true clears the slot's existing assigned items first (gear upgrade). Returns before/after assigned ids and removed ids.", params = { "unit_id", "item_id", "replace=false" } },
}

return M
