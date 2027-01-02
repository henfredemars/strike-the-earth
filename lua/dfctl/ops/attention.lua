-- Things a player would notice and deal with that are easy to miss through dfctl.
local util = require('dfctl.util')
local M = {}

local REQUESTS = { rq_diagnosis = 'diagnosis', rq_immobilize = 'immobilizing', rq_dressing = 'dressing',
    rq_cleaning = 'cleaning', rq_surgery = 'surgery', rq_suture = 'stitches', rq_setting = 'bone setting',
    rq_traction = 'traction', rq_crutch = 'a crutch' }

local function hurt(u)
    local needs = {}
    if u.health then
        for flag, label in pairs(REQUESTS) do
            if u.health.flags[flag] then needs[#needs + 1] = label end
        end
        if #needs == 0 and u.health.flags.needs_healthcare then needs[1] = 'healthcare' end
    end
    table.sort(needs)
    local bleeding, pain = false, false
    for _, w in ipairs(u.body.wounds) do
        if w.syndrome_id == -1 then   -- drink and other syndromes also count as "wounds"
            for _, p in ipairs(w.parts) do
                bleeding = bleeding or p.bleeding > 0
                pain = pain or p.pain > 0
            end
        end
    end
    if #needs > 0 or bleeding or pain then
        return { id = u.id, name = util.unit_brief(u).name, needs = needs,
            bleeding = bleeding or nil, in_pain = pain or nil }
    end
end

local GEAR = { { 'weapon', 'WEAPON' }, { 'body armour', 'ARMOR' }, { 'helmet', 'HELM' }, { 'shield', 'SHIELD' } }

local function unarmed(u)
    local worn = {}
    for _, inv in ipairs(u.inventory) do
        local mode = df.inv_item_role_type[inv.mode]
        if mode == 'Weapon' or mode == 'Worn' then
            local kind = df.item_type[inv.item:getType()]
            -- clothing is also ARMOR; only rated armour counts
            if kind ~= 'ARMOR' or inv.item.subtype.armorlevel > 0 then worn[kind] = true end
        end
    end
    local missing = {}
    for _, g in ipairs(GEAR) do
        if not worn[g[2]] then missing[#missing + 1] = g[1] end
    end
    if #missing > 0 then
        return { id = u.id, name = util.unit_brief(u).name, missing = missing }
    end
end

M._missing_gear = unarmed

-- Buildings nobody is getting on with, named and placed.
local function stuck_builds()
    local out = {}
    for _, b in ipairs(df.global.world.buildings.all) do
        if b:getBuildStage() < b:getMaxBuildStage() then
            for _, job in ipairs(b.jobs) do
                if job.job_type == df.job_type.ConstructBuilding and job.flags.suspend and #out < 10 then
                    local parts = {}
                    for _, ref in ipairs(job.items) do parts[#parts + 1] = util.utf8(dfhack.items.getDescription(ref.item, 0, true)) end
                    -- no item yet is a building waiting for its materials, not a stuck one
                    if #parts > 0 then
                        out[#out + 1] = { id = b.id, type = tostring(df.building_type[b:getType()]),
                            item = table.concat(parts, ', '), x = b.centerx, y = b.centery, z = b.z }
                    end
                end
            end
        end
    end
    return out
end

local function loose_artifacts()
    local out = {}
    for _, it in ipairs(df.global.world.items.other.IN_PLAY) do
        local f = it.flags
        local display = f.artifact and dfhack.items.getGeneralRef(it, df.general_ref_type.BUILDING_DISPLAY_FURNITURE)
        -- one on its pedestal or built as furniture is in_building; one being
        -- carried there is still unplaced
        if f.artifact and not (f.in_building or f.trader or f.removed or f.construction)
                and (display or not f.in_job) then
            -- carried or worn is fine; lying on the floor or in a bin is not on show
            if display or not f.in_inventory or dfhack.items.getContainer(it) then
                local x, y, z = dfhack.items.getPosition(it)
                if x and dfhack.maps.isTileVisible(x, y, z) then
                    local des = dfhack.maps.getTileFlags(x, y, z)
                    out[#out + 1] = { id = it.id, name = util.utf8(dfhack.items.getDescription(it, 0, true)),
                        pos = { x = x, y = y, z = z }, outside = des.outside,
                        type = df.item_type[it:getType()], display_id = display and display.building_id or nil }
                end
            end
        end
    end
    return out
end

local function alerts()
    local out = {}
    for _, a in ipairs(df.global.world.status.announcement_alert) do
        local n = #a.announcement_id + #a.report_unid
        if n > 0 then
            local kind = df.announcement_alert_type[a.type] or tostring(a.type)
            out[#out + 1] = { kind = kind, count = n }
        end
    end
    return out
end

local function free(it)
    local f = it.flags
    if f.forbid or f.dump or f.removed or f.trader or f.construction or f.in_building then return false end
    local x, y, z = dfhack.items.getPosition(it)
    return x and dfhack.maps.isTileVisible(x, y, z)
end

-- Stone and the people and places that turn it into goods.
local function stone(citizens)
    local restricted_kinds = df.global.plotinfo.economic_stone
    local out = { usable = 0, restricted = 0, kinds = {}, miners = 0, picks = 0, crafters = 0,
        idle_crafters = 0, craft_workshops = 0, idle_craft_workshops = 0 }
    for _, it in ipairs(df.global.world.items.other.BOULDER) do
        local mat = dfhack.matinfo.decode(it)
        -- clay is a "boulder" too, but not stone
        if mat and mat.material.flags.IS_STONE and free(it) then
            -- the Stone screen's "restricted": kept for its special use
            if mat.type == 0 and mat.index < #restricted_kinds and restricted_kinds[mat.index] == 1 then
                out.restricted = out.restricted + 1
            elseif mat.material.flags.ITEMS_HARD then
                out.usable = out.usable + 1
                local name = util.utf8(mat.material.state_name.Solid)
                out.kinds[name] = (out.kinds[name] or 0) + 1
            end
        end
    end
    for _, it in ipairs(df.global.world.items.other.WEAPON) do
        if it.subtype.skill_melee == df.job_skill.MINING and free(it) then out.picks = out.picks + 1 end
    end
    for _, u in ipairs(citizens) do
        if u.status.labors[df.unit_labor.MINE] then out.miners = out.miners + 1 end
        if u.status.labors[df.unit_labor.STONE_CRAFT] then
            out.crafters = out.crafters + 1
            if dfhack.units.isJobAvailable(u) then out.idle_crafters = out.idle_crafters + 1 end
        end
    end
    for _, b in ipairs(df.global.world.buildings.other.WORKSHOP_ANY) do
        if b:getType() == df.building_type.Workshop and b:getSubtype() == df.workshop_type.Craftsdwarfs
            and b:getBuildStage() >= b:getMaxBuildStage() then
            out.craft_workshops = out.craft_workshops + 1
            if #b.jobs == 0 then out.idle_craft_workshops = out.idle_craft_workshops + 1 end
        end
    end
    local orders = 0
    for _, o in ipairs(df.global.world.manager_orders.all) do
        if o.job_type == df.job_type.MakeCrafts or o.job_type == df.job_type.MakeGoblet then orders = orders + 1 end
    end
    out.craft_orders = orders
    return out
end

-- Grazing animals nobody has put on grass. Pets follow their owners, so they are left out.
local function unpastured()
    local ids = {}
    for _, u in ipairs(df.global.world.units.active) do
        if util.is_fort_animal(u) and dfhack.units.isGrazer(u) and u.relationship_ids.PetOwner == -1
            and not u.flags1.caged and not u.flags1.chained and not u.flags2.slaughter
            and not util.pasture_of(u) then
            ids[#ids + 1] = u.id
        end
    end
    return ids
end

-- Zones switched off, which nobody uses.
local function zones_off()
    local n = 0
    for _, z in ipairs(df.global.world.buildings.other.ANY_ZONE) do
        if not z.spec_sub_flag.active then n = n + 1 end
    end
    return n
end

-- Squads left under a station or kill order, which keeps them there until cancelled.
local function squad_orders()
    local out = {}
    for _, s in ipairs(df.global.world.squads.all) do
        if s.entity_id == df.global.plotinfo.group_id and #s.orders > 0 then
            local o = s.orders[0]
            if df.squad_order_movest:is_instance(o) then
                out[#out + 1] = { squad_id = s.id, type = 'station',
                    pos = { x = o.pos.x, y = o.pos.y, z = o.pos.z } }
            elseif df.squad_order_kill_listst:is_instance(o) then
                local left = 0
                for _, id in ipairs(o.units) do
                    local u = df.unit.find(id)
                    if u and dfhack.units.isAlive(u) and not u.flags1.inactive then left = left + 1 end
                end
                out[#out + 1] = { squad_id = s.id, type = 'kill', targets_left = left }
            end
        end
    end
    return out
end

-- Whether the manager keeps drink coming, and up to what stock.
local function brewing()
    local out = { stills = 0, manager = dfhack.units.getUnitByNobleRole('manager') ~= nil }
    for _, b in ipairs(df.global.world.buildings.other.WORKSHOP_ANY) do
        if b:getType() == df.building_type.Workshop and b:getSubtype() == df.workshop_type.Still
            and b:getBuildStage() >= b:getMaxBuildStage() then
            out.stills = out.stills + 1
        end
    end
    for _, o in ipairs(df.global.world.manager_orders.all) do
        if o.job_type == df.job_type.CustomReaction and o.reaction_name:find('^BREW_DRINK') then
            local limit = 0   -- no condition: it never stops
            for _, c in ipairs(o.item_conditions) do
                if c.item_type == df.item_type.DRINK then limit = c.compare_val end
            end
            if o.frequency ~= df.workquota_frequency_type.OneTime then
                out.order_limit = math.max(out.order_limit or 0, limit == 0 and 1000000 or limit)
            end
        end
    end
    return out
end

-- Dangerous creatures the player can see on the map and that are loose.
-- Visible loose creatures that steal: their raws say they take items, food or drink.
local function thieves()
    local out = {}
    for _, u in ipairs(df.global.world.units.active) do
        if dfhack.units.isAlive(u) and not u.flags1.caged and not u.flags1.hidden_in_ambush
                and dfhack.units.isVisible(u) and not dfhack.units.isTame(u) and not dfhack.units.isCitizen(u) then
            local f = df.creature_raw.find(u.race).caste[u.caste].flags
            if f.CURIOUS_BEAST_ITEM or f.CURIOUS_BEAST_EATER or f.CURIOUS_BEAST_GUZZLER then
                local x, y, z = dfhack.units.getPosition(u)
                local near, carrying
                for _, c in ipairs(dfhack.units.getCitizens()) do
                    local cx, cy, cz = dfhack.units.getPosition(c)
                    local d = math.max(math.abs(x - cx), math.abs(y - cy), math.abs(z - cz))
                    near = math.min(near or d, d)
                end
                for _, inv in ipairs(u.inventory) do
                    local t = df.inv_item_role_type[inv.mode]
                    if t == 'Hauled' or t == 'Weapon' and f.CURIOUS_BEAST_ITEM then carrying = true end
                end
                out[#out + 1] = { id = u.id, name = util.utf8(dfhack.units.getReadableName(u)), x = x, y = y, z = z,
                    tiles = near, carrying = carrying }
            end
        end
    end
    return out
end

-- Crops set for this season that have no seed, or too few to keep planting. Seeds
-- already in the ground don't count.
local function seedless()
    local season = df.global.cur_season
    local tiles = {}
    for _, b in ipairs(df.global.world.buildings.other.FARM_PLOT) do
        local plant = b.plant_id[season]
        if plant >= 0 and b:getBuildStage() >= b:getMaxBuildStage() then
            tiles[plant] = (tiles[plant] or 0) + (b.x2 - b.x1 + 1) * (b.y2 - b.y1 + 1)
        end
    end
    local seeds = {}
    for _, it in ipairs(df.global.world.items.other.SEEDS) do
        local f = it.flags
        if not (f.forbid or f.trader or f.dump or f.removed or f.garbage_collect or f.in_building) then
            seeds[it.mat_index] = (seeds[it.mat_index] or 0) + it:getStackSize()
        end
    end
    local out = {}
    for plant, n in pairs(tiles) do
        local have = seeds[plant] or 0
        if have < 5 and have < n then
            out[#out + 1] = { crop = util.utf8(df.global.world.raws.plants.all[plant].name), seeds = have, tiles = n }
        end
    end
    table.sort(out, function(a, b) return a.crop < b.crop end)
    return out
end

-- Refuse piles at least 80% covered: nothing stacks there, and what does not fit
-- rots where it lies.
local function full_refuse()
    local out = {}
    for _, b in ipairs(df.global.world.buildings.other.STOCKPILE) do
        if b.settings.flags.refuse then
            local tiles, used, seen = 0, 0, {}
            for x = b.x1, b.x2 do
                for y = b.y1, b.y2 do
                    if dfhack.buildings.containsTile(b, x, y) then tiles = tiles + 1 end
                end
            end
            for _, it in ipairs(dfhack.buildings.getStockpileContents(b)) do
                local key = it.pos.x .. ',' .. it.pos.y
                if not seen[key] then seen[key], used = true, used + 1 end
            end
            if tiles > 0 and used * 5 >= tiles * 4 then
                out[#out + 1] = { id = b.id, used = used, tiles = tiles }
            end
        end
    end
    return out
end

-- Temples and guildhalls promised, and how far the best one has got.
local function agreements()
    local listed = require('dfctl.ops.petitions')['petitions.list']({}, {})
    return listed and listed.promised or {}
end

-- Crops a cook could use up, seed and all, once there is a kitchen.
local function kitchen()
    for _, b in ipairs(df.global.world.buildings.other.WORKSHOP_ANY) do
        if b:getType() == df.building_type.Workshop and b:getSubtype() == df.workshop_type.Kitchen then
            return require('dfctl.ops.kitchen')._crops_at_risk()
        end
    end
    return {}
end

-- A meeting waiting behind the DIPLOMACY box, or a diplomat still waiting to
-- meet our leader, who may also be the broker.
local function diplomat()
    if df.global.game.main_interface.diplomacy.open then return nil end
    for _, p in ipairs(df.global.plotinfo.dipscript_popups) do
        local u = df.unit.find(p.meeting_holder_actor)
        return { ready = true, visitor = u and util.unit_name(u) or nil,
            days_left = p.moment_time_left > 0 and p.moment_time_left // 1200 or nil }
    end
    local unmet = false
    for _, m in ipairs(df.global.plotinfo.dip_meeting_info) do unmet = unmet or m.cur_step >= 0 end
    if not unmet then return nil end
    for _, u in ipairs(df.global.world.units.active) do
        if dfhack.units.isDiplomat(u) and dfhack.units.isAlive(u) then
            local leader = dfhack.units.getUnitByNobleRole('mayor') or dfhack.units.getUnitByNobleRole('expedition_leader')
            local broker = dfhack.units.getUnitByNobleRole('broker')
            return { leader = leader and util.unit_name(leader) or nil,
                leader_is_broker = leader ~= nil and broker == leader }
        end
    end
end

-- The medical dwarf does not staff a hospital: it needs a doctor appointed to it,
-- or each of the three specialists.
local function has_doctor(location_id)
    local held = {}
    for _, o in ipairs(df.global.world.occupations.all) do
        if o.location_id == location_id and o.site_id == df.global.plotinfo.site_id and o.unit_id >= 0 then
            local u = util.unit_by_id(o.unit_id)
            if u and dfhack.units.isAlive(u) then held[df.occupation_type[o.type]] = true end
        end
    end
    return held.DOCTOR or (held.DIAGNOSTICIAN and held.SURGEON and held.BONE_DOCTOR) or false
end

-- DFHack's own "citizens are stranded" notification, which the player sees on screen.
-- It decides who counts; the largest connected group is never listed.
local function stranded()
    local groups, _, main = reqscript('warn-stranded').getStrandedGroups()
    local out = {}
    for _, g in ipairs(groups) do
        local names = {}
        for _, u in ipairs(g.units) do names[#names + 1] = util.unit_name(u) end
        local x, y, z = dfhack.units.getPosition(g.units[1])
        out[#out + 1] = { count = #g.units, names = names, x = x, y = y, z = z }
    end
    return out
end

-- Water a dwarf can carry to a patient: a built well over water, or an active
-- water source zone with water on it.
local function has_water()
    local function water(x, y, z)
        local flags = dfhack.maps.getTileFlags(x, y, z)
        return flags and flags.flow_size > 0 and not util.is_magma(flags.liquid_type)
    end
    for _, b in ipairs(df.global.world.buildings.all) do
        if b:getType() == df.building_type.Well and b:getBuildStage() >= b:getMaxBuildStage() then
            for z = b.z - 1, 0, -1 do
                if water(b.x1, b.y1, z) then return true end
                local tt = dfhack.maps.getTileType(b.x1, b.y1, z)
                local shape = tt and df.tiletype_shape[df.tiletype.attrs[tt].shape]
                if shape ~= 'EMPTY' and shape ~= 'RAMP_TOP' then break end
            end
        elseif b:getType() == df.building_type.Civzone and b.type == df.civzone_type.WaterSource
                and b.spec_sub_flag.active then
            for x = b.x1, b.x2 do
                for y = b.y1, b.y2 do
                    if water(x, y, b.z) then return true end
                end
            end
        end
    end
    return false
end

local function any_item(list, fits)
    for _, it in ipairs(df.global.world.items.other[list]) do
        local f = it.flags
        if not (f.forbid or f.trader or f.removed or f.garbage_collect or f.dump or f.construction
                or f.in_building) and (not fits or fits(it)) then return true end
    end
    return false
end

local function made_of(id)
    return function(it)
        local mat = dfhack.matinfo.decode(it)
        return mat ~= nil and mat.material.id == id
    end
end

local function has_workshop(kind, custom)
    for _, b in ipairs(df.global.world.buildings.other.WORKSHOP_ANY) do
        if b:getBuildStage() >= b:getMaxBuildStage() then
            if custom then
                local def = b:getCustomType() >= 0 and df.building_def.find(b:getCustomType())
                if def and def.code == custom then return true end
            elseif df.workshop_type[b:getSubtype()] == kind then
                return true
            end
        end
    end
    return false
end

-- Why there is no soap: each missing link of the chain, with what to do about it.
local function soap_blockers()
    local out = {}
    if not has_workshop(nil, 'SOAP_MAKER') then out[#out + 1] = "no Soap Maker's Workshop (build.workshop type=Soapmaker)" end
    if not any_item('LIQUID_MISC', made_of('LYE')) then
        out[#out + 1] = 'no lye (ash: workorder.add job=MakeAsh at a Wood Furnace, then job=MakeLye at an Ashery'
            .. (has_workshop('Ashery') and ')' or ', which is not built)')
    end
    if not (any_item('GLOB', made_of('TALLOW')) or any_item('LIQUID_MISC', made_of('OIL'))) then
        out[#out + 1] = 'no tallow or oil ('
            .. (any_item('GLOB', made_of('FAT'))
                and 'render the fat: workorder.add job=CustomReaction reaction=RENDER_FAT'
                or 'butcher an animal, then render its fat at a Kitchen')
            .. '; stop the kitchen cooking tallow)'
    end
    if #out == 0 then
        for _, o in ipairs(df.global.world.manager_orders.all) do
            if o.job_type == df.job_type.CustomReaction and o.reaction_name:find('^MAKE_SOAP') then
                return { 'the makings are there and soap is on order: check that the order is approved and a soap maker is free' }
            end
        end
        out[1] = 'the makings are there but none is ordered (workorder.add job=CustomReaction reaction=MAKE_SOAP_FROM_TALLOW)'
    end
    return out
end

-- What a patient would go without. Things in use still count.
local function hospital_short()
    local any = any_item
    local out = {}
    if not has_water() then out[#out + 1] = 'water' end
    if not any('BUCKET') then out[#out + 1] = 'bucket' end
    if not any('THREAD') then out[#out + 1] = 'thread' end
    if not any('CLOTH') then out[#out + 1] = 'cloth' end
    if not any('BAR', function(it)
        local mat = dfhack.matinfo.decode(it)
        return mat and mat.material.flags.SOAP
    end) then out[#out + 1] = 'soap' end
    return out
end

local function has(list, want)
    for _, v in ipairs(list) do if v == want then return true end end
    return false
end

M["fort.attention"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local wounded, unequipped, soldiers, stressed = {}, {}, 0, 0
    local citizens = dfhack.units.getCitizens()
    local members = 0   -- residents can't serve, so the squad is sized without them
    for _, u in ipairs(citizens) do
        if not dfhack.units.isResident(u) then members = members + 1 end
        wounded[#wounded + 1] = hurt(u)
        -- the two worst of the faces the player sees
        if dfhack.units.getStressCategory(u) <= 1 then stressed = stressed + 1 end
        if u.military.squad_id >= 0 then
            soldiers = soldiers + 1
            unequipped[#unequipped + 1] = unarmed(u)
        end
    end
    local hospital, no_doctor = false, {}
    for _, loc in ipairs(df.global.world.world_data.active_site[0].buildings) do
        if loc:getType() == df.abstract_building_type.HOSPITAL and not loc.flags.DOES_NOT_EXIST then
            hospital = true
            if not has_doctor(loc.id) then no_doctor[#no_doctor + 1] = loc.id end
        end
    end
    local pending = {}
    for _, id in ipairs(df.global.plotinfo.petitions) do pending[#pending + 1] = id end
    local short = hospital and hospital_short() or {}
    return {
        moods = util.strange_moods(), wounded = wounded, hospital = hospital, hospitals_without_doctor = no_doctor, hostiles = #require('dfctl.ops.secure')._hostiles(), siege = require('dfctl.ops.secure')._siege(ctx),
        wildlife = require('dfctl.ops.secure')._wildlife(), stressed = stressed,
        petitions_pending = #pending, petitions = require('dfctl.ops.petitions')._pending(),
        soldiers = soldiers, soldiers_missing_gear = unequipped, squad_orders = squad_orders(),
        unpastured_grazers = unpastured(), zones_off = zones_off(),
        loose_artifacts = loose_artifacts(),
        unhonoured_dead = require('dfctl.ops.memorial')._unhonoured(),
        crimes = require('dfctl.ops.justice')._open(),
        alerts = alerts(), stranded = stranded(),
        thieves = thieves(), seedless = seedless(), stuck_builds = stuck_builds(), full_refuse = full_refuse(),
        stone = stone(citizens),
        brewing = brewing(), population = members,
        hospital_short = short, soap_blockers = has(short, 'soap') and soap_blockers() or nil,
        nobles = require('dfctl.ops.nobles')._demands(), agreements = agreements(), kitchen = kitchen(), diplomat = diplomat(),
    }
end

local function thought_text(e)
    if df.unit_thought_type[e.thought] == 'NeedsUnfulfilled' then
        return 'unmet need: ' .. tostring(df.need_type[e.subthought])
    end
    if df.unit_thought_type[e.thought] == 'Syndrome' then
        local s = df.syndrome.find(e.subthought)
        if s and s.syn_name ~= '' then return 'due to ' .. s.syn_name end
    end
    local a = df.unit_thought_type.attrs[e.thought]
    local text = a and a.caption
    if not text or text == '[varying]' or text == '[multiple]' or text:find('%[varying%]') then
        text = a and a.xml_caption or tostring(df.unit_thought_type[e.thought])
    end
    return (text:gsub('[%[%]]', ''))
end

-- The last season of every citizen's Thoughts screen, added up.
M["fort.thoughts"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local limit, le = util.integer(args.limit or 8, 'limit', { min = 1, max = 100 })
    if not limit then return nil, le end
    local now = df.global.cur_year * 403200 + df.global.cur_year_tick
    local found = { lifting = {}, lowering = {} }
    for _, u in ipairs(dfhack.units.getCitizens()) do
        local soul = u.status.current_soul
        for _, e in ipairs(soul and soul.personality.emotions or {}) do
            local feeling = df.emotion_type.attrs[e.type]
            -- the divider's sign says which way a feeling moves stress
            local divider = feeling and feeling.divider or 0
            if divider ~= 0 and e.thought >= 0 and now - (e.year * 403200 + e.year_tick) <= 100800 then
                local side = found[divider < 0 and 'lifting' or 'lowering']
                local text = util.utf8(thought_text(e))
                local row = side[text] or { thought = text, dwarves = 0, times = 0, seen = {} }
                side[text] = row
                row.times = row.times + 1
                if not row.seen[u.id] then row.seen[u.id], row.dwarves = true, row.dwarves + 1 end
            end
        end
    end
    local out = {}
    for side, rows in pairs(found) do
        local list = {}
        for _, row in pairs(rows) do row.seen = nil; list[#list + 1] = row end
        table.sort(list, function(a, b)
            if a.dwarves ~= b.dwarves then return a.dwarves > b.dwarves end
            return a.thought < b.thought
        end)
        while #list > limit do list[#list] = nil end
        out[side] = list
    end
    return out
end

M._meta = {
    ["fort.thoughts"] = { read = true, description = "What has lifted and lowered citizens' moods over the last season (their Thoughts screens added up), by how many dwarves felt it; for choosing what to build or change", params = { "limit=8" } },
    ["fort.attention"] = { read = true, description = "What needs a decision: strange moods, wounded, unanswered petitions, squad size, soldiers missing gear, artifacts lying loose, open alert groups, usable stone, craft capacity, stranded citizens, visible thieving creatures, crops short of seed and refuse piles 80% full", params = {} },
}

return M
