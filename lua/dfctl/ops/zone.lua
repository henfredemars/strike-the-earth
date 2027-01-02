-- Zones and the locations (temple, tavern, guildhall, hospital, library) made from
-- them. A zone is a kind of building with no material ("civzone"); a location is a
-- separate record on the fort's site that lists the zones it occupies.
local util = require('dfctl.util')
local M = {}

local function all_zones()
    local out = {}
    local all = df.global.world.buildings.all
    for i = 0, #all - 1 do
        local b = all[i]
        if b and b:getType() == df.building_type.Civzone then out[#out + 1] = b end
    end
    return out
end

local AUTO_LOCATION = { Temple = 'temple', Library = 'library' }
local LOCATION_SPECS = {
    temple = {
        class = 'abstract_building_templest',
        configure = function(loc)
            pcall(function() loc.deity_data.Religion = -1 end)
            pcall(function()
                loc.contents.desired_instruments = 5
                loc.contents.need_more.instruments = true
            end)
        end,
    },
    library = {
        class = 'abstract_building_libraryst',
        configure = function(loc)
            pcall(function()
                loc.contents.desired_paper = 10
                loc.contents.need_more.paper = true
            end)
        end,
    },
    tavern = {
        class = 'abstract_building_inn_tavernst',
        configure = function(loc)
            pcall(function()
                loc.contents.desired_goblets = 10
                loc.contents.desired_instruments = 5
                loc.contents.need_more.goblets = true
                loc.contents.need_more.instruments = true
            end)
        end,
    },
    hospital = {
        class = 'abstract_building_hospitalst',
        configure = function(loc)
            pcall(function()
                local c = loc.contents
                c.desired_splints = 5
                c.desired_thread = 75000
                c.desired_cloth = 50000
                c.desired_crutches = 5
                c.desired_powder = 750
                c.desired_buckets = 2
                c.desired_soap = 750
                for _, k in ipairs({ 'splints', 'thread', 'cloth', 'crutches', 'powder', 'buckets', 'soap' }) do
                    c.need_more[k] = true
                end
            end)
        end,
    },
    guildhall = {
        class = 'abstract_building_guildhallst',
        needs_profession = true,
    },
}

local function find_site_building(site, loc_id)
    if not site then return nil, nil end
    for i = 0, #site.buildings - 1 do
        local lb = site.buildings[i]
        if lb and lb.id == loc_id then return lb, i end
    end
    return nil, nil
end

local function location_type_name(loc_id)
    if not loc_id or loc_id < 0 then return nil end
    local ok, site = pcall(dfhack.world.getCurrentSite)
    if not ok or not site then return nil end
    local lb = find_site_building(site, loc_id)
    if not lb then return nil end
    local tname = nil
    pcall(function()
        local t = lb:getType()
        tname = tostring(df.abstract_building_type[t] or t)
    end)
    return tname
end

-- The religions citizens belong to and the gods they worship, with how many:
-- what the Locations screen offers when a temple is founded.
local function faiths()
    local religions, gods = {}, {}
    for _, u in ipairs(dfhack.units.getCitizens()) do
        local hf = df.historical_figure.find(u.hist_figure_id)
        for _, link in ipairs(hf and hf.entity_links or {}) do
            local r = df.histfig_entity_link_memberst:is_instance(link) and df.historical_entity.find(link.entity_id)
            if r and r.type == df.historical_entity_type.Religion then
                religions[r.id] = (religions[r.id] or 0) + 1
            end
        end
        for _, link in ipairs(hf and hf.histfig_links or {}) do
            if link:getType() == df.histfig_hf_link_type.DEITY then
                gods[link.target_hf] = (gods[link.target_hf] or 0) + 1
            end
        end
    end
    return religions, gods
end

local function chosen_dedication(args)
    if args.religion ~= nil and args.deity ~= nil then return nil, 'give religion= or deity=, not both' end
    local religions, gods = faiths()
    local by_religion = args.religion ~= nil
    local id = tonumber(by_religion and args.religion or args.deity)
    if not id or not (by_religion and religions or gods)[id] then
        return nil, 'no citizen follows that: pick an id from zone.religions'
    end
    return { deity_type = df.religious_practice_type[by_religion and 'RELIGION_ENID' or 'WORSHIP_HFID'],
        deity_data = { Religion = id } }
end

M['zone.religions'] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local religions, gods = faiths()
    local out = { religions = {}, gods = {} }
    for id, n in pairs(religions) do
        out.religions[#out.religions + 1] = { religion = id, name = util.english(df.historical_entity.find(id).name), followers = n }
    end
    for id, n in pairs(gods) do
        out.gods[#out.gods + 1] = { deity = id, name = util.english(df.historical_figure.find(id).name), followers = n }
    end
    for _, list in pairs(out) do table.sort(list, function(a, b) return a.followers > b.followers end) end
    return out
end

-- A guild records its hall on its own link to the site; the Locations screen
-- writes this, and without it the guild goes on asking for one.
local function guild_links(site, profession)
    local out = {}
    for _, e in ipairs(df.global.world.entities.all) do
        if e.type == df.historical_entity_type.Guild then
            for _, g in ipairs(e.guild_professions) do
                if g.profession == profession then
                    for _, link in ipairs(e.site_links) do
                        if link.target == site.id then out[#out + 1] = { guild = e, link = link } end
                    end
                end
            end
        end
    end
    return out
end

local function profile_index(link, loc_id)
    for i, p in ipairs(link.ab_profile) do
        if p.id == loc_id then return i end
    end
end

-- Names of the guilds newly told that this hall is theirs.
local function link_guildhall(site, hall)
    local told = {}
    for _, row in ipairs(guild_links(site, hall.contents.profession)) do
        if not profile_index(row.link, hall.id) then
            row.link.ab_profile:insert('#', { new = true, id = hall.id })
            local flags = row.link.ab_profile[#row.link.ab_profile - 1].purpose_flag
            flags.residence, flags.headquarters = true, true
            told[#told + 1] = util.english(row.guild.name)
        end
    end
    return told
end

local function unlink_guildhall(site, hall)
    for _, row in ipairs(guild_links(site, hall.contents.profession)) do
        local i = profile_index(row.link, hall.id)
        if i then row.link.ab_profile:erase(i) end
    end
end

-- Turn a zone into a location. There is no DFHack call for it, so this builds what
-- the Locations screen would: a record of the right class, given an owner and a
-- name, added to the site's buildings, with the zone and the record pointing at
-- each other.
local function attach_location(zone, loc_type, args)
    local spec = LOCATION_SPECS[loc_type]
    if not spec then
        return nil, 'unknown location type: ' .. tostring(loc_type)
            .. ' (choices: ' .. table.concat(util.sorted_keys(LOCATION_SPECS), ', ') .. ')'
    end
    local ok, site = pcall(dfhack.world.getCurrentSite)
    if not ok or not site then return nil, 'cannot attach location: no current fort site' end
    local class = df[spec.class]
    if not class then return nil, 'location class unavailable: ' .. spec.class end
    local loc = class:new()
    if spec.needs_profession then
        local pname = args.profession and tostring(args.profession):upper() or nil
        local prof = pname and df.profession[pname] or nil
        if prof == nil then
            return nil, 'guildhall location requires a valid profession (e.g. profession=Mason)'
        end
        pcall(function() loc.contents.profession = prof end)
    end
    local dedication
    if loc_type == 'temple' and (args.religion ~= nil or args.deity ~= nil) then
        dedication, e = chosen_dedication(args)
        if not dedication then return nil, e end
    end
    if args.petition ~= nil and loc_type == 'temple' then
        -- the god or faith the petitioners asked for, as picked on the Locations screen
        local a = df.agreement.find(tonumber(args.petition) or -1)
        local d = a and a.details[0]
        if not d or df.agreement_details_type[d.type] ~= 'Location' then
            return nil, 'petition= must be a temple petition id (see petitions.list)'
        end
        dedication = d.data.Location
    end
    -- Locations are numbered per site.
    loc.id = site.next_building_id
    loc.site_id = site.id
    -- A random two-part name from the language's word table, as the game names them.
    pcall(function()
        loc.pos.x, loc.pos.y = site.pos.x, site.pos.y
    end)
    loc.site_owner_id = -1
    pcall(function()
        for _, link in ipairs(site.entity_links) do
            local he = df.historical_entity.find(link.entity_id)
            if he and he.type == df.historical_entity_type.SiteGovernment then
                loc.site_owner_id = he.id
                break
            end
        end
    end)
    pcall(function()
        loc.name.has_name = true
        loc.name.parts_of_speech.FirstAdjective = df.part_of_speech.Adjective
        local wt = df.global.world.raws.language.word_table[0][35]
        if wt and #wt.words.Adjectives > 0 and #wt.words.TheX > 0 then
            loc.name.words.FirstAdjective = wt.words.Adjectives[math.random(0, #wt.words.Adjectives - 1)]
            loc.name.words.TheX = wt.words.TheX[math.random(0, #wt.words.TheX - 1)]
        end
    end)
    local function apply_flags(lb)
        -- as the game makes them: a guildhall is for members, the rest are open
        local open = loc_type ~= 'guildhall'
        pcall(function()
            lb.flags.VISITORS_ALLOWED = open
            lb.flags.NON_CITIZENS_ALLOWED = open
            lb.flags.MEMBERS_ONLY = not open
        end)
    end
    apply_flags(loc)
    if spec.configure then spec.configure(loc) end
    -- The site keeps its own copy, so flags and settings are applied again to it.
    site.buildings:insert('#', loc)
    site.next_building_id = site.next_building_id + 1
    local stored = site.buildings[#site.buildings - 1]
    apply_flags(stored)
    if spec.configure then spec.configure(stored) end
    -- after configure, which leaves a temple dedicated to nobody
    if dedication then
        stored.deity_type = dedication.deity_type
        stored.deity_data.Religion = dedication.deity_data.Religion   -- one number, whichever kind it is
    end
    stored.contents.building_ids:insert('#', zone.id)
    zone.site_id = site.id
    zone.location_id = loc.id
    -- The game keeps lists of zones by kind; re-filing the zone puts it on the
    -- location's lists.
    zone:uncategorize()
    zone:categorize(true)
    if loc_type == 'guildhall' then link_guildhall(site, stored) end
    return loc.id
end

-- Which way the shooting goes, by the side the shooters stand on.
local SHOOT_FROM = { left = { 1, 0 }, right = { -1, 0 }, top = { 0, 1 }, bottom = { 0, -1 } }

local function zone_brief(b)
    local assigned = nil
    if b.assigned_unit_id and b.assigned_unit_id >= 0 then
        assigned = b.assigned_unit_id
    end
    local loc_id = nil
    pcall(function()
        if b.location_id and b.location_id >= 0 then loc_id = b.location_id end
    end)
    return {
        id = b.id,
        type = tostring(df.civzone_type[b:getSubtype()]),
        subtype = b:getSubtype(),
        name = (b.name and b.name ~= '') and b.name or nil,
        pos = { x = b.x1, y = b.y1, z = b.z },
        width = b.x2 - b.x1 + 1,
        height = b.y2 - b.y1 + 1,
        assigned_unit_id = assigned,
        location_id = loc_id,
        location_type = loc_id and location_type_name(loc_id) or nil,
        active = b.spec_sub_flag.active,
    }
end

local function find_zone(id)
    for _, z in ipairs(all_zones()) do
        if z.id == id then return z end
    end
    return nil
end

-- Whether a rectangle shares a tile with a zone. A zone need not fill its
-- bounding box: one painted around another has holes, marked in its extents.
local function tiles_overlap(zone, pos, width, height)
    for x = math.max(pos.x, zone.x1), math.min(pos.x + width - 1, zone.x2) do
        for y = math.max(pos.y, zone.y1), math.min(pos.y + height - 1, zone.y2) do
            if dfhack.buildings.containsTile(zone, x, y) then return true end
        end
    end
    return false
end

-- Paint a zone, as dragging one out on screen does. All arguments are checked
-- first, so a refusal leaves nothing half made; `location` (implied for temples and
-- libraries) then turns it into a place with its own record.
M["zone.create"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local pos, e = util.pos(args)
    if not pos then return nil, e end
    local type_name = tostring(args.type or 'MeetingHall')
    local subtype = df.civzone_type[type_name]
    if subtype == nil or type(subtype) ~= 'number' or subtype < 0 then
        return nil, 'unknown civzone type: ' .. type_name .. ' (examples: MeetingHall, Pen, Bedroom, Office, DiningHall, Dormitory, Barracks, Tomb, Library, Temple)'
    end
    local width; width, e = util.integer(args.width, 'width', { min = 1, max = 60 }); if not width then return nil, e end
    local height; height, e = util.integer(args.height, 'height', { min = 1, max = 60 }); if not height then return nil, e end
    if width * height > 500 then return nil, 'zone too large (limit 500 tiles)' end
    local okrect, rerr = util.require_rect(pos, width, height, 'zone')
    if not okrect then return nil, rerr end
    local assigned = args.assigned_unit_id
    if assigned ~= nil then
        assigned = util.integer(assigned, 'assigned_unit_id', { min = 0 })
        if not assigned then return nil, 'assigned_unit_id must be a non-negative integer' end
        local owner = util.unit_by_id(assigned)
        if not owner then return nil, 'assigned_unit_id does not match a unit' end
        if not dfhack.units.isCitizen(owner) then
            return nil, 'assigned_unit_id ' .. assigned .. ' is not a citizen'
        end
    end
    -- The game shares a tile's furniture and visitors badly between two zones:
    -- a coffin, for one, goes to whichever tomb covered it first.
    for _, other in ipairs(df.global.world.buildings.other.ACTIVITY_ZONE) do
        if other.z == pos.z and tiles_overlap(other, pos, width, height) then
            local kind = df.civzone_type[other.type]
            return nil, ('this overlaps zone %d (%s): choose other tiles, or zone.remove id=%d first')
                :format(other.id, kind, other.id)
        end
    end
    -- a room is worth what lies inside its zone, so one tile makes a poor one
    if width * height == 1 and (type_name == 'Office' or type_name == 'DiningHall' or type_name == 'Bedroom') then
        ctx.warn(('a one-tile %s is worth very little: cover the whole room, furniture included'):format(type_name))
    end
    local shoot_from = nil
    if args.shoot_from ~= nil then
        if type_name ~= 'ArcheryRange' then return nil, 'shoot_from= is for an ArcheryRange zone' end
        shoot_from = SHOOT_FROM[tostring(args.shoot_from):lower()]
        if not shoot_from then return nil, 'shoot_from must be left, right, top or bottom' end
    elseif type_name == 'ArcheryRange' then
        return nil, 'an ArcheryRange needs shoot_from=left|right|top|bottom: the side soldiers stand on, '
            .. 'opposite the archery targets'
    end
    local loc_arg = args.location and tostring(args.location):lower() or nil
    local location_type = loc_arg or AUTO_LOCATION[type_name]
    if args.religion ~= nil or args.deity ~= nil then
        if location_type ~= 'temple' then return nil, 'religion= and deity= dedicate a temple' end
        local ok, ce = chosen_dedication(args)   -- before any zone is made
        if not ok then return nil, ce end
    end
    if loc_arg and not LOCATION_SPECS[loc_arg] then
        return nil, 'unknown location type: ' .. loc_arg
            .. ' (choices: ' .. table.concat(util.sorted_keys(LOCATION_SPECS), ', ') .. ')'
    end
    if location_type == 'guildhall' then
        local pname = args.profession and tostring(args.profession):upper() or nil
        if not pname or df.profession[pname] == nil then
            return nil, 'guildhall location requires a valid profession (e.g. profession=Mason)'
        end
    end
    -- `extents` marks which tiles of the bounding box belong to the zone: all of them here.
    local extents = util.make_extents(width, height)
    local fields = {
        assigned_unit_id = assigned or -1,
        room = { x = pos.x, y = pos.y, width = width, height = height, extents = extents },
    }
    if args.name then fields.name = tostring(args.name) end
    local ok, bld, berr = pcall(dfhack.buildings.constructBuilding, {
        type = df.building_type.Civzone, subtype = subtype, abstract = true,
        pos = pos, width = width, height = height, fields = fields,
    })
    if not ok then return nil, 'construct zone failed: ' .. tostring(bld) end
    if not bld then return nil, 'cannot place zone: ' .. tostring(berr) end
    local found = find_zone(bld.id)
    if not found then return nil, 'zone was not found after creation' end
    -- as a zone painted by hand: left off, nobody uses it (no animal is led to a pasture)
    found.spec_sub_flag.active = true
    if shoot_from then
        found.zone_settings.archery.dir_x, found.zone_settings.archery.dir_y = shoot_from[1], shoot_from[2]
    end
    if type_name == 'SandCollection' then
        local sand = false
        for x = pos.x, pos.x + width - 1 do
            for y = pos.y, pos.y + height - 1 do sand = sand or util.tile_is_sand(x, y, pos.z) end
        end
        if not sand then ctx.warn('no sand in this zone: nothing can be collected here') end
    end
    if assigned then
        found.assigned_unit_id = assigned
    end
    local location_id = nil
    if location_type then
        local loc_id, lerr = attach_location(found, location_type, args)
        if not loc_id then
            pcall(dfhack.buildings.deconstruct, found)
            return nil, lerr
        end
        location_id = loc_id
    end
    local out = zone_brief(found)
    if assigned then out.assigned_unit_id = assigned end
    if location_id then
        out.location_id = location_id
        out.location_type = location_type_name(location_id) or location_type
    end
    out.revealed = util.auto_reveal(args, {
        x = math.floor((pos.x + pos.x + width - 1) / 2),
        y = math.floor((pos.y + pos.y + height - 1) / 2),
        z = pos.z,
    })
    return out
end

M["zone.list"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local out = {}
    for _, z in ipairs(all_zones()) do out[#out + 1] = zone_brief(z) end
    table.sort(out, function(a, b) return a.id < b.id end)
    return { count = #out, zones = out }
end

M["zone.assign_unit"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local id, e = util.integer(args.id, 'id', { min = 0 }); if not id then return nil, e end
    local z = find_zone(id)
    if not z then return nil, 'no zone with id ' .. id end
    local uid, ue = util.integer(args.unit_id, 'unit_id', { min = 0 }); if not uid then return nil, ue end
    local u = util.unit_by_id(uid)
    if not u then return nil, 'no unit with id ' .. uid end
    if not dfhack.units.isCitizen(u) then return nil, 'unit ' .. uid .. ' is not a citizen; only citizens can own zones' end
    z.assigned_unit_id = uid
    local found = find_zone(id)
    return { id = id, assigned_unit_id = found and found.assigned_unit_id or uid }
end

-- Undo an animal's pasture, both halves of the link.
local function release(u)
    for i = #u.general_refs - 1, 0, -1 do
        local ref = u.general_refs[i]
        if ref:getType() == df.general_ref_type.BUILDING_CIVZONE_ASSIGNED then
            local old = df.building.find(ref.building_id)
            if old then
                for j = #old.assigned_units - 1, 0, -1 do
                    if old.assigned_units[j] == u.id then old.assigned_units:erase(j) end
                end
            end
            u.general_refs:erase(i)
            ref:delete()
        end
    end
end

M["zone.assign_animal"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local ids = args.unit_ids or { args.unit_id }
    if type(ids) ~= 'table' or #ids == 0 then return nil, 'give unit_id, or unit_ids as a list' end
    local zone
    if args.id ~= nil then
        local id, e = util.integer(args.id, 'id', { min = 0 }); if not id then return nil, e end
        zone = find_zone(id)
        if not zone then return nil, 'no zone with id ' .. id end
        if zone:getSubtype() ~= df.civzone_type.Pen then return nil, 'zone ' .. id .. ' is not a Pen/Pasture' end
    end
    local units = {}
    for _, v in ipairs(ids) do
        local uid, e = util.integer(v, 'unit_id', { min = 0 }); if not uid then return nil, e end
        local u = util.unit_by_id(uid)
        if not u or not util.is_fort_animal(u) then return nil, ('unit %d is not an animal of this fort'):format(uid) end
        if u.flags1.chained then return nil, ('unit %d is chained: free it first'):format(uid) end
        -- As on the pasture screen, a caged animal is assigned like any other: a dwarf lets it out.
        if u.flags1.caged and not zone then
            return nil, ('unit %d is caged: give the id of a pasture to have it let out'):format(uid)
        end
        units[#units + 1] = u
    end
    local done = {}
    for _, u in ipairs(units) do
        release(u)
        if zone then
            u.general_refs:insert('#', { new = df.general_ref_building_civzone_assignedst, building_id = zone.id })
            zone.assigned_units:insert('#', u.id)
        end
        done[#done + 1] = u.id
    end
    return { zone_id = zone and zone.id or nil, unit_ids = done }
end

M["zone.set_active"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local active, ae = util.bool_arg(args.active, 'active', true)
    if active == nil then return nil, ae end
    local every, ee = util.bool_arg(args.all, 'all', false)
    if every == nil then return nil, ee end
    local zones
    if every then
        zones = all_zones()
    else
        local id, e = util.integer(args.id, 'id', { min = 0 }); if not id then return nil, e end
        local z = find_zone(id)
        if not z then return nil, 'no zone with id ' .. id end
        zones = { z }
    end
    local changed = {}
    for _, z in ipairs(zones) do
        if z.spec_sub_flag.active ~= active then
            z.spec_sub_flag.active = active
            changed[#changed + 1] = z.id
        end
    end
    return { active = active, changed = changed }
end

M["zone.remove"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local id, e = util.integer(args.id, 'id', { min = 0 }); if not id then return nil, e end
    local z = find_zone(id)
    if not z then return nil, 'no zone with id ' .. id end
    local loc_id = nil
    pcall(function()
        if z.location_id and z.location_id >= 0 then loc_id = z.location_id end
    end)
    local ok, res = pcall(dfhack.buildings.deconstruct, z)
    if not ok then return nil, 'remove failed: ' .. tostring(res) end
    local removed_location = false
    if loc_id then
        pcall(function()
            local site = dfhack.world.getCurrentSite()
            local lb, idx = find_site_building(site, loc_id)
            if lb then
                local bidx = nil
                for k = 0, #lb.contents.building_ids - 1 do
                    if lb.contents.building_ids[k] == id then bidx = k; break end
                end
                if bidx and #lb.contents.building_ids > 1 then
                    lb.contents.building_ids:erase(bidx)
                else
                    if lb:getType() == df.abstract_building_type.GUILDHALL then unlink_guildhall(site, lb) end
                    site.buildings:erase(idx)
                    removed_location = true
                end
            else
                removed_location = true
            end
        end)
    end
    return {
        id = id, removed = find_zone(id) == nil,
        location_id = loc_id, removed_location = loc_id and removed_location or nil,
    }
end

-- Burrows -----------------------------------------------------------------
local function burrow_list_raw()
    local out = {}
    for _, b in ipairs(df.global.plotinfo.burrows.list) do out[#out + 1] = b end
    return out
end

M["burrow.create"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local name, e = util.str(args.name, 'name', { minlen = 1, maxlen = 40 }); if not name then return nil, e end
    for _, b in ipairs(burrow_list_raw()) do
        if b.name == name then return nil, 'burrow already exists: ' .. name end
    end
    local ok, b = pcall(function()
        local burrows = df.global.plotinfo.burrows
        local nb = df.burrow:new()
        nb.id = burrows.next_id
        burrows.next_id = burrows.next_id + 1
        nb.name = name
        nb.symbol_index = 0
        nb.texture_r, nb.texture_g, nb.texture_b = 255, 255, 255
        nb.texture_br, nb.texture_bg, nb.texture_bb = 0, 0, 0
        burrows.list:insert('#', nb)
        return nb
    end)
    if not ok then return nil, 'create burrow failed: ' .. tostring(b) end
    return { id = b.id, name = b.name }
end

M["burrow.add_rect"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local name, e = util.str(args.name, 'name', { minlen = 1 }); if not name then return nil, e end
    local b = dfhack.burrows.findByName(name)
    if not b then return nil, 'no burrow named ' .. name end
    local p1, err1 = util.pos({ x = args.x1, y = args.y1, z = args.z1 }); if not p1 then return nil, err1 end
    local p2, err2 = util.pos({ x = args.x2, y = args.y2, z = args.z2 }); if not p2 then return nil, err2 end
    if p2.x < p1.x then p1.x, p2.x = p2.x, p1.x end
    if p2.y < p1.y then p1.y, p2.y = p2.y, p1.y end
    if p2.z < p1.z then p1.z, p2.z = p2.z, p1.z end
    local add, ae = util.bool_arg(args.add, 'add', true)
    if add == nil then return nil, ae end
    local okt1, te1 = util.require_tile(p1, 'burrow rectangle start')
    if not okt1 then return nil, te1 end
    local okt2, te2 = util.require_tile(p2, 'burrow rectangle end')
    if not okt2 then return nil, te2 end
    local total = (p2.x - p1.x + 1) * (p2.y - p1.y + 1) * (p2.z - p1.z + 1)
    if total > 5000 then return nil, 'burrow rectangle too large (limit 5000)' end
    local changed = 0
    for z = p1.z, p2.z do
        for x = p1.x, p2.x do
            for y = p1.y, p2.y do
                local pos = { x = x, y = y, z = z }
                if dfhack.maps.isValidTilePos(pos) then
                    dfhack.burrows.setAssignedTile(b, pos, add)
                    changed = changed + 1
                end
            end
        end
    end
    return { name = name, id = b.id, requested = total, changed = changed, add = add }
end

M["burrow.assign_unit"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local name, e = util.str(args.name, 'name', { minlen = 1 }); if not name then return nil, e end
    local b = dfhack.burrows.findByName(name)
    if not b then return nil, 'no burrow named ' .. name end
    local uid, ue = util.integer(args.unit_id, 'unit_id', { min = 0 }); if not uid then return nil, ue end
    local u = util.unit_by_id(uid)
    if not u then return nil, 'no unit with id ' .. uid end
    local enable = util.bool(args.enabled, true)
    if enable == nil then return nil, 'enabled must be boolean' end
    local confirm, ce = util.bool_arg(args.confirm, 'confirm', false)
    if confirm == nil then return nil, ce end
    local alerts = df.global.plotinfo.alerts.list
    local st = #alerts > 1 and alerts[1]   -- the civilian one only exists once set up
    for i = 0, (st and #st.burrows or 0) - 1 do
        if enable and not confirm and st.burrows[i] == b.id then
            return nil, '"' .. name .. '" is the civilian-alert burrow: burrow.civalert active=true already sends civilians there. '
                .. 'Assigned dwarves stay confined after the alert ends. confirm=true if you mean it'
        end
    end
    dfhack.burrows.setAssignedUnit(b, u, enable)
    local assigned = dfhack.burrows.isAssignedUnit(b, u)
    if enable and assigned then
        ctx.warn('assigning a unit to burrow "' .. name .. '" restricts that unit to burrow tiles even without civilian alert; use burrow.civalert registration without assigned units unless confinement is intended')
    end
    return { burrow = name, unit_id = uid, assigned = assigned, enabled = enable,
        warning = enable and assigned and 'burrow assignment restricts work/movement to burrow tiles' or nil }
end

M["burrow.list"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local out = {}
    for _, b in ipairs(burrow_list_raw()) do
        out[#out + 1] = {
            id = b.id,
            name = b.name,
            assigned_units = (function()
                local ids = {}
                for _, u in ipairs(dfhack.units.getCitizens()) do
                    if dfhack.burrows.isAssignedUnit(b, u) then ids[#ids + 1] = u.id end
                end
                return ids
            end)(),
            blocks = #dfhack.burrows.listBlocks(b),
        }
    end
    table.sort(out, function(a, b) return a.id < b.id end)
    return { count = #out, burrows = out }
end

M["burrow.civalert"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local civ = reqscript('gui/civ-alert')
    if not civ then return nil, 'cannot load gui/civ-alert module' end
    local name = args.name and tostring(args.name) or nil
    local enabled, ee = util.bool_arg(args.enabled, 'enabled', true)
    if enabled == nil then return nil, ee end
    local active = nil
    if args.active ~= nil then
        active, ee = util.bool_arg(args.active, 'active', true)
        if active == nil then return nil, ee end
    end
    if active == false and civ.can_clear_alarm() and #require('dfctl.ops.secure')._hostiles() > 0 then
        local confirm, cf = util.bool_arg(args.confirm, 'confirm', false)
        if confirm == nil then return nil, cf end
        if not confirm then return nil, 'enemies are in sight: ending the alert sends civilians back out. confirm=true if you mean it' end
    end
    if name == nil and active == nil then
        return nil, 'specify name (add/remove a civilian-alert burrow) and/or active=true/false'
    end
    if name then
        local b = dfhack.burrows.findByName(name)
        if not b then return nil, 'no burrow named ' .. name end
        if enabled then civ.add_civalert_burrow(b.id) else civ.remove_civalert_burrow(b.id) end
    end
    if active == true then
        if not civ.can_sound_alarm() then return nil, 'civilian alert has no burrows assigned; add one with burrow.civalert name=...' end
        civ.sound_alarm()
    elseif active == false then
        civ.clear_alarm()
    end
    local out = { active = civ.can_clear_alarm(), can_sound = civ.can_sound_alarm(), burrows = {} }
    pcall(function()
        local list = df.global.plotinfo.alerts.list
        local st = list[1]
        if st then
            for i = 0, #st.burrows - 1 do out.burrows[#out.burrows + 1] = st.burrows[i] end
        end
    end)
    return out
end

M["burrow.remove"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local name, e = util.str(args.name, 'name', { minlen = 1 }); if not name then return nil, e end
    local b = dfhack.burrows.findByName(name)
    if not b then return nil, 'no burrow named ' .. name end
    local id = b.id
    local cleared_units = 0
    for _, u in ipairs(dfhack.units.getCitizens()) do
        if dfhack.burrows.isAssignedUnit(b, u) then
            local ok = pcall(dfhack.burrows.setAssignedUnit, b, u, false)
            if ok then cleared_units = cleared_units + 1 end
        end
    end
    pcall(dfhack.burrows.clearUnits, b)
    local block_count = 0
    pcall(function() block_count = #dfhack.burrows.listBlocks(b) end)
    pcall(dfhack.burrows.clearTiles, b)
    pcall(function()
        local civ = reqscript('gui/civ-alert')
        if civ and civ.remove_civalert_burrow then civ.remove_civalert_burrow(id) end
    end)
    local list = df.global.plotinfo.burrows.list
    local idx = nil
    for i = 0, #list - 1 do
        if list[i] == b then idx = i; break end
    end
    if idx == nil then return nil, 'burrow "' .. name .. '" found but not in burrow list' end
    list:erase(idx)
    return { id = id, name = name, removed = true,
        cleared_units = cleared_units, cleared_blocks = block_count }
end

-- What the Locations screen shows: each temple, guildhall, tavern and so on, with its value.
-- Staff posts someone holds at a location.
local function staff(id)
    local out = {}
    for _, o in ipairs(df.global.world.occupations.all) do
        if o.location_id == id and o.site_id == df.global.plotinfo.site_id and o.unit_id >= 0 then
            local u = util.unit_by_id(o.unit_id)
            out[#out + 1] = { role = df.occupation_type[o.type], unit_id = o.unit_id,
                name = u and util.unit_name(u) or nil }
        end
    end
    return out
end

-- A temple to an organized religion can have a priest. The post belongs to the
-- religion, under its own title, not to the fort's nobles or the staff list.
local function religion_of(l)
    if df.abstract_building_type[l:getType()] ~= 'TEMPLE'
            or l.deity_type ~= df.religious_practice_type.RELIGION_ENID then return nil end
    local r = df.historical_entity.find(l.deity_data.Religion)
    if not r then return nil end
    for i, p in ipairs(r.positions.own) do
        if p.code == 'PRIEST' then return r, p, i end
    end
    return r
end

local function is_member(u, religion)
    local hf = df.historical_figure.find(u.hist_figure_id)
    for _, link in ipairs(hf and hf.entity_links or {}) do
        if link.entity_id == religion.id then return true end
    end
    return false
end

local function members(religion)
    local n = 0
    for _, u in ipairs(dfhack.units.getCitizens()) do
        if is_member(u, religion) then n = n + 1 end
    end
    return n
end

local function position(r, code)
    for i, p in ipairs(r.positions.own) do
        if p.code == code then return p, i end
    end
end

local function seat(r, pos)
    for _, a in ipairs(r.positions.assignments) do
        if a.position_id == pos.id and a.st_id == df.global.plotinfo.site_id then return a end
    end
end

local function find_location(id)
    for _, l in ipairs(df.global.world.world_data.active_site[0].buildings) do
        if l.id == id and not l.flags.DOES_NOT_EXIST then return l end
    end
    return nil, 'no location with id ' .. id .. ' (see zone.locations)'
end

local function followers(r)
    local out = {}
    for _, u in ipairs(dfhack.units.getCitizens()) do
        if dfhack.units.isAdult(u) and is_member(u, r) then
            if #out == 15 then break end
            out[#out + 1] = { unit_id = u.id, name = util.unit_name(u) }
        end
    end
    return out
end

local function priesthood(l)
    local r, pos = religion_of(l)
    if not r then return nil end
    local out = { religion = util.english(r.name),
        title = pos and util.utf8(pos.name[0]), members = members(r), priests = {}, eligible = followers(r) }
    for _, u in ipairs(dfhack.units.getCitizens()) do
        for _, held in ipairs(dfhack.units.getNoblePositions(u) or {}) do
            if held.entity.id == r.id and held.position.code == 'PRIEST' then
                out.priests[#out.priests + 1] = { unit_id = u.id, name = util.unit_name(u) }
            end
        end
    end
    local high = position(r, 'HIGH_PRIEST')
    if high and seat(r, high) then
        out.high_priest = { title = util.utf8(high.name[0]) }
        local hf = df.historical_figure.find(seat(r, high).histfig)
        out.high_priest.name = hf and util.english(hf.name) or nil
    end
    return out
end

function M._locations()
    local out = {}
    for _, l in ipairs(df.global.world.world_data.active_site[0].buildings) do
        if not l.flags.DOES_NOT_EXIST then
            local ok, c = pcall(function() return l:getContents() end)
            if ok and c then
                out[#out + 1] = { id = l.id, type = df.abstract_building_type[l:getType()],
                    name = util.english(l:getName()),
                    value = c.location_value, zones = #c.building_ids, staff = staff(l.id),
                    priesthood = priesthood(l) }
            end
        end
    end
    return out
end

M['zone.locations'] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local out = M._locations()
    return { count = #out, locations = out }
end

-- What the temple's "Recognize priesthood" button writes: an empty post in the
-- religion, tied to this site, and the religion's link to the site.
local function recognize(r, pos, pos_index)
    local sid = df.global.plotinfo.site_id
    local a = df.entity_position_assignment:new()
    a.id = r.positions.next_assignment_id
    r.positions.next_assignment_id = a.id + 1
    a.position_id, a.position_vector_idx, a.st_id = pos.id, pos_index, sid
    a.histfig, a.histfig2, a.squad_id, a.ab_id, a.assigned_army_controller_id = -1, -1, -1, -1, -1
    a.vassal_of_entity_id, a.vassal_of_position_profile_id = -1, -1
    r.positions.assignments:insert('#', a)
    for _, link in ipairs(r.site_links) do
        if link.target == sid then return a end
    end
    local site = df.world_site.find(sid)
    local link = df.entity_site_link:new()
    link.target, link.entity_id, link.type, link.link_strength = sid, r.id, 4, 100
    link.target_site_x, link.target_site_y = site.pos.x, site.pos.y
    link.entity_cache_index, link.position_profile_id, link.start_hr, link.end_hr = -1, -1, -1, -1
    link.last_checked_army_year, link.last_checked_army_year_tick = -1, -1
    link.flags.residence, link.flags.base_of_operation = true, true
    r.site_links:insert('#', link)     -- the entity and the site share the one record
    site.entity_links:insert('#', link)
    return a
end

local function appoint(r, pos, a, hf)
    a.histfig, a.histfig2 = hf.id, hf.id
    require('dfctl.ops.nobles')._add_responsibilities(r, pos, a)
    hf.entity_links:insert('#', { new = df.histfig_entity_link_positionst, entity_id = r.id,
        entity_vector_idx = -1, assignment_id = a.id, assignment_vector_idx = -1,
        link_strength = 100, start_year = df.global.cur_year })
    hf.flags.chatworthy, hf.flags.never_cull = true, true
    df.global.world.history.events:insert('#', { new = df.history_event_add_hf_entity_linkst,
        id = df.global.hist_event_next_id, year = df.global.cur_year, seconds = df.global.cur_year_tick,
        civ = r.id, histfig = hf.id, link_type = df.histfig_entity_link_type.POSITION, position_id = pos.id,
        appointer_hfid = -1, promise_to_hfid = -1 })
    df.global.hist_event_next_id = df.global.hist_event_next_id + 1
    r.flags.evaluate_position_profile_activity = true
    df.global.world.flags.an_entity_has_evaluate_position_profile_activity = true
end

-- What the post's remove button writes: the seat empties, the holder's link
-- becomes a former one, and history records it.
local function release(r, pos, a)
    local hf = df.historical_figure.find(a.histfig)
    a.histfig = -1
    require('dfctl.ops.nobles')._remove_responsibilities(r, pos, a)
    if not hf then return end
    for i = #hf.entity_links - 1, 0, -1 do
        local link = hf.entity_links[i]
        if df.histfig_entity_link_positionst:is_instance(link) and link.entity_id == r.id
                and link.assignment_id == a.id then
            hf.entity_links:insert('#', { new = df.histfig_entity_link_former_positionst, entity_id = r.id,
                entity_vector_idx = link.entity_vector_idx, assignment_id = a.id,
                link_strength = link.link_strength, start_year = link.start_year, end_year = df.global.cur_year })
            hf.entity_links:erase(i)
            link:delete()
        end
    end
    df.global.world.history.events:insert('#', { new = df.history_event_remove_hf_entity_linkst,
        id = df.global.hist_event_next_id, year = df.global.cur_year, seconds = df.global.cur_year_tick,
        civ = r.id, histfig = hf.id, link_type = df.histfig_entity_link_type.POSITION, position_id = pos.id })
    df.global.hist_event_next_id = df.global.hist_event_next_id + 1
    r.flags.evaluate_position_profile_activity = true
    df.global.world.flags.an_entity_has_evaluate_position_profile_activity = true
end

-- The "Recognize priesthood" button also marks a temple promise to that
-- religion as kept, which is all that keeps it: no priest need be seated.
local function keep_promises(r, place)
    local kept = 0
    local temples = reqscript('list-agreements').get_fort_agreements(true)   -- approved, still open
    for _, a in ipairs(temples) do
        local d = a.details[0]
        if d.type == df.agreement_details_type.Location then
            local want = d.data.Location
            if want.deity_type == df.religious_practice_type.RELIGION_ENID and want.deity_data.Religion == r.id
                    and place:getContents().location_tier >= want.tier then
                a.flags.convicted_accepted = true
                kept = kept + 1
            end
        end
    end
    return kept > 0 or nil
end

-- The posts set from code: the profession each gives and the medical labors it
-- switches on, as seen to change when the Locations screen made the appointment
-- (each checked against an on-screen appointment). PERFORMER is not here: its
-- profession (Dancer, Performer, ...) follows the dwarf's skills by a rule we do
-- not know, so zone.assign_role_ui clicks it.
local POSTS = {
    TAVERN_KEEPER = { at = 'INN_TAVERN', profession = 'TAVERN_KEEPER' },
    SCHOLAR = { at = 'LIBRARY', profession = 'SCHOLAR' },
    SCRIBE = { at = 'LIBRARY', profession = 'SCRIBE' },
    DOCTOR = { at = 'HOSPITAL', profession = 'DOCTOR', labors = { 'DIAGNOSE', 'SURGERY', 'BONE_SETTING' } },
    DIAGNOSTICIAN = { at = 'HOSPITAL', profession = 'DIAGNOSER', labors = { 'DIAGNOSE' } },
    SURGEON = { at = 'HOSPITAL', profession = 'SURGEON', labors = { 'SURGERY' } },
    BONE_DOCTOR = { at = 'HOSPITAL', profession = 'BONE_SETTER', labors = { 'BONE_SETTING' } },
}
-- occupation types that are a post at a location (not mercenary or monster slayer)
local LOCATION_POSTS = { PERFORMER = true }
for name in pairs(POSTS) do LOCATION_POSTS[name] = true end

local function set_labors(u, post, on)
    for _, name in ipairs(post and post.labors or {}) do u.status.labors[df.unit_labor[name]] = on end
end

-- An occupation record is one seat at a location. The world, the location and
-- (when filled) the unit all point at the same record.
local function new_seat(place, kind)
    local o = df.occupation:new()
    o.id = df.global.occupation_next_id
    df.global.occupation_next_id = o.id + 1
    o.type, o.unit_id, o.histfig_id, o.group_id = kind, -1, -1, -1
    o.location_id, o.site_id = place.id, df.global.plotinfo.site_id
    df.global.world.occupations.all:insert('#', o)
    place.occupations:insert('#', o)
    return o
end

local function vacant_seat(place, kind)
    for _, o in ipairs(place.occupations) do
        if o.type == kind and o.unit_id == -1 then return o end
    end
end

-- A dwarf holds one location post at a time; taking another empties the old seat.
local function leave_posts(u)
    for i = #u.occupations - 1, 0, -1 do
        local o = u.occupations[i]
        local role = df.occupation_type[o.type]
        if LOCATION_POSTS[role] then
            set_labors(u, POSTS[role], false)
            o.unit_id, o.histfig_id = -1, -1
            u.occupations:erase(i)
        end
    end
end

M['zone.assign_role'] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local id, e = util.integer(args.location, 'location', { min = 0 }); if not id then return nil, e end
    local uid, ue = util.integer(args.unit_id, 'unit_id', { min = 0 }); if not uid then return nil, ue end
    local role = tostring(args.role or ''):upper()
    if role == 'PERFORMER' then
        return nil, 'a performer is appointed on screen: zone.assign_role_ui location=N role=PERFORMER unit_id=N'
    end
    local post = POSTS[role]
    if not post then return nil, 'role must be one of: ' .. table.concat(util.sorted_keys(POSTS), ', ') end
    local place, pe = find_location(id); if not place then return nil, pe end
    local name = util.english(place:getName())
    if df.abstract_building_type[place:getType()] ~= post.at then
        return nil, ('%s has no %s post: that belongs to a %s'):format(name, role, post.at)
    end
    local u = util.unit_by_id(uid)
    local hf = u and df.historical_figure.find(u.hist_figure_id)
    if not (u and hf and dfhack.units.isCitizen(u) and dfhack.units.isAlive(u) and dfhack.units.isAdult(u)) then
        return nil, 'unit ' .. uid .. ' is not a living adult citizen'
    end
    -- the screen offers no hospital posts before then
    if post.at == 'HOSPITAL' and not dfhack.units.getUnitByNobleRole('chief_medical_dwarf') then
        return nil, 'hospital posts need a chief medical dwarf first: nobles.assign position=CHIEF_MEDICAL_DWARF'
    end
    local kind = df.occupation_type[role]
    local out = { location = name, role = role, unit_id = uid, name = util.unit_name(u) }
    for _, o in ipairs(u.occupations) do
        if o.location_id == place.id and o.site_id == df.global.plotinfo.site_id and o.type == kind then
            out.already = true
            return out
        end
    end
    leave_posts(u)
    local seat_record = vacant_seat(place, kind) or new_seat(place, kind)
    seat_record.unit_id, seat_record.histfig_id = u.id, hf.id
    u.occupations:insert('#', seat_record)
    -- the screen always leaves one empty seat of the kind for the next appointment
    if not vacant_seat(place, kind) then new_seat(place, kind) end
    set_labors(u, post, true)
    local job, old = df.profession[post.profession], u.profession
    u.profession = job
    df.global.world.history.events:insert('#', {
        new = df.history_event_change_hf_jobst,
        id = df.global.hist_event_next_id,
        year = df.global.cur_year,
        seconds = df.global.cur_year_tick,
        hfid = hf.id,
        new_job = job,
        old_job = old,
        site = df.global.plotinfo.site_id,
        region = -1,
        layer = -1,
    })
    df.global.hist_event_next_id = df.global.hist_event_next_id + 1
    return out
end

M['zone.assign_priest'] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local id, e = util.integer(args.location, 'location', { min = 0 }); if not id then return nil, e end
    local uid, ue = util.integer(args.unit_id, 'unit_id', { min = 0 }); if not uid then return nil, ue end
    local place, pe = find_location(id); if not place then return nil, pe end
    local name = util.english(place:getName())
    local r, pos, pos_index = religion_of(place)
    if not (r and pos) then
        return nil, name .. ' is not a temple to an organized religion, so it can have no priest'
    end
    local u = util.unit_by_id(uid)
    local hf = u and df.historical_figure.find(u.hist_figure_id)
    if not (u and hf and dfhack.units.isCitizen(u) and dfhack.units.isAdult(u) and is_member(u, r)) then
        local ids = {}
        for _, f in ipairs(followers(r)) do ids[#ids + 1] = f.unit_id end
        return nil, 'unit ' .. uid .. " is not an adult citizen who follows the temple's religion; "
            .. (#ids > 0 and ('these are: unit_id ' .. table.concat(ids, ', ')) or 'no adult citizen does')
    end

    local high = tostring(args.post or 'priest'):lower() == 'high_priest'
    if args.post ~= nil and not high and tostring(args.post):lower() ~= 'priest' then
        return nil, 'post must be priest or high_priest'
    end
    local replace, be = util.bool_arg(args.replace, 'replace', false)
    if replace == nil then return nil, be end
    if high then
        pos, pos_index = position(r, 'HIGH_PRIEST')
        if not (pos and seat(r, pos)) then
            return nil, name .. ' has no high priest post yet: zone.recognize_high_priest_ui first'
        end
    end
    local post = seat(r, pos)
    local out = { location = name, title = util.utf8(pos.name[0]), unit_id = uid, name = util.unit_name(u),
        recognized_now = post == nil }
    if post and post.histfig == hf.id then
        out.already, out.promise_kept = true, keep_promises(r, place)
        return out
    elseif post and post.histfig ~= -1 and not replace then
        return nil, name .. ' already has a ' .. out.title .. ': replace=true to put this unit in their place'
    end
    if not post then
        local c = place:getContents()
        if c.location_tier < 1 then
            return nil, ('%s offers no priest until it is a temple (worth 2000): the game has it at %d, '
                .. 'and recounts only every week or so'):format(name, c.location_value)
        end
        local n = members(r)
        if n < 10 then return nil, ('%s needs 10 worshippers for a priest and has %d'):format(name, n) end
        post = recognize(r, pos, pos_index)
    elseif post.histfig ~= -1 then
        local old = df.historical_figure.find(post.histfig)
        out.replaced = old and util.english(old.name) or nil
        release(r, pos, post)
    end
    -- one office each: a priest made high priest leaves the lower seat, as the game does
    for _, code in ipairs({ 'PRIEST', 'HIGH_PRIEST' }) do
        local other = position(r, code)
        local held = other and other.id ~= pos.id and seat(r, other)
        if held and held.histfig == hf.id then
            release(r, other, held)
            out.left_post = util.utf8(other.name[0])
        end
    end
    appoint(r, pos, post, hf)
    out.promise_kept = keep_promises(r, place)
    return out
end

-- the checks before pressing "Recognize high priest" (bin/dfctl presses it)
M['zone.high_priest_ui'] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local id, e = util.integer(args.location, 'location', { min = 0 }); if not id then return nil, e end
    local l; l, e = find_location(id); if not l then return nil, e end
    local r, pos = religion_of(l)
    if not (r and pos and seat(r, pos)) then return nil, 'that temple has no recognized priesthood yet' end
    local high = position(r, 'HIGH_PRIEST')
    if high and seat(r, high) then return { already = true, title = util.utf8(high.name[0]) } end
    local c = l:getContents()
    if c.location_tier < 2 then
        return nil, ('a high priest needs a temple complex (worth 10000); the game has it at %d')
            :format(c.location_value)
    end
    local zone = c.building_ids[0]
    if args.select then df.global.game.main_interface.civzone.cur_bld = df.building.find(zone) end
    return { zone = zone }
end

-- For halls made before zone.create told the guild.
M['zone.link_guildhalls'] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local site = dfhack.world.getCurrentSite()
    local linked = {}
    for _, b in ipairs(site.buildings) do
        if b:getType() == df.abstract_building_type.GUILDHALL and not b.flags.DOES_NOT_EXIST then
            for _, name in ipairs(link_guildhall(site, b)) do
                linked[#linked + 1] = { location = b.id, guild = name }
            end
        end
    end
    return { count = #linked, linked = linked }
end

M._meta = {
    ['zone.assign_role'] = { read = false, description = "Appoint a citizen to a location's post: TAVERN_KEEPER, SCHOLAR, SCRIBE, DOCTOR, DIAGNOSTICIAN, SURGEON or BONE_DOCTOR (performers: zone.assign_role_ui)", params = { "location", "role", "unit_id" } },
    ['zone.link_guildhalls'] = { read = false, description = "Record each existing guildhall with its guild, for a guild that keeps petitioning for a hall the fort already has", params = {} },
    ['zone.assign_priest'] = { read = false, description = "Give a temple's religion its priest (or post=high_priest): recognizes the priesthood if needed (temple worth 2000, 10 worshippers) and appoints an adult follower; replace=true removes the holder", params = { "location", "unit_id", "post", "replace" } },
    ['zone.religions'] = { read = true, description = 'Religions and gods citizens follow, for zone.create type=Temple religion=ID or deity=ID', params = {} },
    ['zone.high_priest_ui'] = { read = false, description = 'Checks for zone.recognize_high_priest_ui, which presses the temple complex button (location=ID)', params = { 'location', 'select' } },
    ['zone.locations'] = { read = true, description = 'Temples, guildhalls, taverns, libraries and hospitals with their value, as the Locations screen shows, and who holds their posts (zone.assign_role, zone.assign_priest); a temple to a religion also shows its priesthood', params = {} },
    ["zone.create"] = { read = false, description = "Create a civzone (MeetingHall, Pen, Bedroom, Office, DiningHall, Dormitory, Barracks, Tomb, Library, Temple, ...). Temple and Library zones auto-attach a no-deity/location abstract building; optional location=tavern|library|temple|hospital|guildhall attaches another location type (guildhall needs profession=...; temple petition=ID dedicates it as that petition asks)", params = { "shoot_from", "type", "x", "y", "z", "width", "height", "name", "assigned_unit_id", "location", "profession", "petition", "religion", "deity", "class", "configure", "details", "needs_profession" } },
    ["zone.list"] = { read = true, description = "List civzones" },
    ["zone.assign_unit"] = { read = false, description = "Assign a unit to a zone (bedroom/office)", params = { "id", "unit_id" } },
    ["zone.assign_animal"] = { read = false, description = "Put animals in a Pen/Pasture zone (a dwarf lets caged ones out); without id, take them out of theirs", params = { "unit_id or unit_ids", "id (zone)" } },
    ["zone.set_active"] = { read = false, description = "Switch a zone on or off, as its button does; all=true for every zone", params = { "id", "all=false", "active=true" } },
    ["zone.remove"] = { read = false, description = "Remove a civzone by id", params = { "id" } },
    ["burrow.create"] = { read = false, description = "Create a named burrow", params = { "name" } },
    ["burrow.add_rect"] = { read = false, description = "Add/remove a rectangle of tiles to/from a burrow", params = { "name", "x1", "y1", "z1", "x2", "y2", "z2", "add" } },
    ["burrow.assign_unit"] = { read = false, description = "Assign/unassign a citizen to a burrow (confines them to it; not for the civilian alert burrow)", params = { "name", "unit_id", "enabled", "confirm=false" } },
    ["burrow.list"] = { read = true, description = "List burrows with assigned citizens and block count" },
    ["burrow.remove"] = { read = false, description = "Remove a named burrow, clearing its unit assignments, tiles and civilian-alert registration", params = { "name" } },
    ["burrow.civalert"] = { read = false, description = "Configure civilian alert: add/remove a burrow (name, enabled) and activate/clear alarm (active)", params = { "name", "enabled", "active", "confirm=false (end it with enemies in sight)" } },
}

return M
