-- Buildings: workshops, furniture, constructions, bridges, levers and farm plots.
-- A placed building is only a request: dwarves must still bring materials and
-- build it, so placements the fort cannot supply or reach are refused up front.
local util = require('dfctl.util')
local M = {}

local FURNITURE = {
    Chair = true, Bed = true, Table = true, Coffin = true, Box = true, Cabinet = true,
    Statue = true, Weaponrack = true, Armorstand = true, Door = true, Floodgate = true,
    Hatch = true, GrateWall = true, GrateFloor = true, WindowGlass = true, WindowGem = true,
    Cage = true, Chain = true, AnimalTrap = true, NestBox = true, OfferingPlace = true,
    Bookcase = true, DisplayFurniture = true, Instrument = true, Slab = true,
    TractionBench = true, ArcheryTarget = true, Hive = true,
}

local function eligible_builder_count(required_labors)
    local n = 0
    local ok, citizens = pcall(dfhack.units.getCitizens)
    if not ok or not citizens then return 0 end
    for _, u in ipairs(citizens) do
        local adult = false
        pcall(function() adult = dfhack.units.isAdult(u) end)
        if adult then
            for _, name in ipairs(required_labors) do
                local lv = df.unit_labor[name]
                if lv and u.status.labors[lv] == true then
                    n = n + 1
                    break
                end
            end
        end
    end
    return n
end

local function norm_build_key(s)
    return tostring(s or ''):lower():gsub("[-_%s']", '')
end

-- Vanilla workshops such as the Soap Maker's Workshop are raw building_defs
-- under workshop_type.Custom, not entries in df.workshop_type.
local function find_custom_workshop_def(name)
    local want = norm_build_key(name)
    if want == 'soapshop' then want = 'soapmaker' end
    local all = df.global.world.raws.buildings.all
    local exact, near = {}, {}
    for i = 0, #all - 1 do
        local d = all[i]
        local code, dname, btype = '', '', nil
        pcall(function() code = util.utf8(tostring(d.code or '')) end)
        pcall(function() dname = util.utf8(tostring(d.name or '')) end)
        pcall(function() btype = d.building_type end)
        if btype == df.building_type.Workshop then
            local nc, nn = norm_build_key(code), norm_build_key(dname)
            if nc == want or nn == want then
                exact[#exact + 1] = d
            elseif (want ~= '' and nc:find(want, 1, true)) or (want ~= '' and nn:find(want, 1, true)) then
                near[#near + 1] = string.format('%s (%s)', dname, code)
            end
        end
    end
    if #exact == 1 then return exact[1], nil end
    if #exact > 1 then
        local names = {}
        for _, d in ipairs(exact) do names[#names + 1] = tostring(d.code) end
        return nil, 'ambiguous custom workshop type: ' .. tostring(name) .. '; matches: ' .. table.concat(names, ', ')
    end
    if #near > 0 then
        return nil, 'unknown custom workshop type: ' .. tostring(name) .. '; matches: ' .. table.concat(near, ', ')
    end
    return nil, 'no custom workshop named ' .. tostring(name)
end

local function plant_name(index)
    if not index or index < 0 then return nil end
    local plants = df.global.world.raws.plants.all
    local p = plants[index]
    if not p then return nil end
    local n = p.name_plural or p.name or p.id
    return n and util.utf8(tostring(n)) or tostring(p.id or index)
end

local function farm_crops(b)
    local crops, ids = {}, {}
    pcall(function()
        for season = 0, 3 do
            local id = b.plant_id[season]
            ids[season + 1] = id
            crops[season + 1] = plant_name(id)
        end
    end)
    return crops, ids
end

-- A screw pump is two tiles in a line. It is named for the side it pumps from:
-- the dwarf stands on the input tile (that side), the output tile blocks the way,
-- water comes from one level below, beside the input, and leaves beside the output.
local PUMP_FROM = {
    north = { dir = 'FromNorth', dx = 0, dy = -1 },
    south = { dir = 'FromSouth', dx = 0, dy = 1 },
    west = { dir = 'FromWest', dx = -1, dy = 0 },
    east = { dir = 'FromEast', dx = 1, dy = 0 },
}

local function pump_tiles(input, side)
    local d = PUMP_FROM[side]
    local function step(n, dz) return { x = input.x + d.dx * n, y = input.y + d.dy * n, z = input.z + (dz or 0) } end
    return { input = step(0), output = step(-1), source = step(1, -1), above_source = step(1), outlet = step(-2) }
end

-- What the player can see of a tile beside a pump.
local function pump_view(pos)
    if not dfhack.maps.isValidTilePos(pos) then return { x = pos.x, y = pos.y, z = pos.z, off_map = true } end
    local out = { x = pos.x, y = pos.y, z = pos.z }
    if not dfhack.maps.isTileVisible(pos.x, pos.y, pos.z) then
        out.hidden = true
        return out
    end
    local flags = dfhack.maps.getTileFlags(pos)
    out.shape = tostring(df.tiletype_shape[df.tiletype.attrs[dfhack.maps.getTileType(pos)].shape])
    if flags.flow_size > 0 then
        out.liquid = util.is_magma(flags.liquid_type) and 'magma' or 'water'
        out.depth = flags.flow_size
    end
    return out
end

local function pump_report(input, side)
    local t = pump_tiles(input, side)
    return {
        from = side, input = t.input, output = t.output, source = pump_view(t.source),
        above_source = pump_view(t.above_source), outlet = pump_view(t.outlet),
    }
end

-- What would stop this pump from moving anything, in the player's terms.
local function pump_problems(r)
    local out = {}
    local open = { EMPTY = true, RAMP_TOP = true }
    if r.source.hidden or r.source.off_map then
        out[#out + 1] = 'the source tile has not been seen'
    elseif not r.source.liquid then
        out[#out + 1] = 'there is no liquid on the source tile now'
    elseif r.source.depth < 2 then
        out[#out + 1] = 'the source is under 2/7 deep, too shallow to pump'
    elseif r.source.liquid == 'magma' then
        out[#out + 1] = 'the source is magma: all three parts must be magma-safe'
    end
    if r.above_source.shape and not open[r.above_source.shape] then
        out[#out + 1] = 'the tile above the source must be open space (channel it); it is '
            .. r.above_source.shape
    end
    if r.outlet.shape == 'WALL' or r.outlet.off_map then
        out[#out + 1] = 'the outlet tile is solid: the water has nowhere to go'
    end
    return out
end

-- One building as the operations report it: common fields, then what matters for
-- its kind. build_stage below max_build_stage means it is not finished.
-- What a player sees looking down a well's shaft: the water, or what stops the bucket.
local function water_below(pos)
    for z = pos.z - 1, 0, -1 do
        local flags = dfhack.maps.getTileFlags(pos.x, pos.y, z)
        if not flags or flags.hidden then return { found = false, z = z, why = 'unexplored' } end
        if flags.flow_size > 0 then
            if util.is_magma(flags.liquid_type) then return { found = false, z = z, why = 'magma' } end
            return { found = true, z = z, depth = flags.flow_size, stagnant = flags.water_stagnant or nil,
                salt = flags.water_salt or nil }
        end
        local shape = df.tiletype_shape[df.tiletype.attrs[dfhack.maps.getTileType(pos.x, pos.y, z)].shape]
        if shape ~= 'EMPTY' and shape ~= 'RAMP_TOP' then
            return { found = false, z = z, why = shape:lower():gsub('_', ' ') }
        end
    end
    return { found = false, z = 0, why = 'nothing' }
end

local function building_brief(b)
    local name = nil
    pcall(function() name = b:getName() end)
    if name == '' then name = nil else name = util.utf8(name) end
    local jobs = 0
    pcall(function() jobs = #b.jobs end)
    local btype = tostring(df.building_type[b:getType()])
    local out = {
        id = b.id,
        type = btype,
        subtype = b:getSubtype(),
        custom = b:getCustomType(),
        name = name,
        pos = { x = b.x1, y = b.y1, z = b.z },
        width = b.x2 - b.x1 + 1,
        height = b.y2 - b.y1 + 1,
        jobs = jobs,
        build_stage = (function() local ok, v = pcall(function() return b:getBuildStage() end); return ok and v or nil end)(),
        max_build_stage = (function() local ok, v = pcall(function() return b:getMaxBuildStage() end); return ok and v or nil end)(),
    }
    pcall(function()
        for _, j in ipairs(b.jobs) do
            if j.flags.suspend then out.suspended = true end
        end
    end)
    if btype == 'Workshop' then
        out.kind = tostring(df.workshop_type[out.subtype])
    elseif btype == 'Furnace' then
        out.kind = tostring(df.furnace_type[out.subtype])
    end
    if btype == 'FarmPlot' then
        local crops, ids = farm_crops(b)
        out.crops = crops
        out.plant_ids = ids
    elseif btype == 'Door' or btype == 'Hatch' then
        pcall(function()
            out.locked = b.door_flags.forbidden == true
            out.closed = b.door_flags.closed == true
            out.operated_by_mechanisms = b.door_flags.operated_by_mechanisms == true
        end)
    elseif btype == 'Trap' then
        pcall(function()
            out.trap_type = tostring(df.trap_type[b.trap_type] or b.trap_type)
            out.state = b.state
            out.mechanism_count = #b.contained_items
            out.linked_targets = {}
            for i = 0, #b.linked_mechanisms - 1 do
                local m = b.linked_mechanisms[i]
                local tref = dfhack.items.getGeneralRef(m, df.general_ref_type.BUILDING_HOLDER)
                if tref then
                    local tg = tref:getBuilding()
                    if tg then out.linked_targets[#out.linked_targets + 1] = { id = tg.id, type = tostring(df.building_type[tg:getType()]) } end
                end
            end
        end)
    elseif btype == 'Well' then
        out.water = water_below({ x = b.x1, y = b.y1, z = b.z })
    elseif btype == 'ScrewPump' then
        out.pump_manually = b.pump_manually
        for side, d in pairs(PUMP_FROM) do
            if b.direction == df.screw_pump_direction[d.dir] then
                -- the input tile is the one on the pumped-from side
                local input = { x = d.dx > 0 and b.x2 or b.x1, y = d.dy > 0 and b.y2 or b.y1, z = b.z }
                for k, v in pairs(pump_report(input, side)) do out[k] = v end
            end
        end
    elseif btype == 'Bridge' then
        pcall(function()
            out.direction = tostring(b.direction)
            out.gate_flags = {}
            for k, v in pairs(b.gate_flags) do
                if type(v) == 'boolean' then out.gate_flags[tostring(k)] = v end
            end
        end)
    end
    return out
end

local function find_building(id)
    local all = df.global.world.buildings.all
    for i = 0, #all - 1 do
        if all[i] and all[i].id == id then return all[i] end
    end
    return nil
end

local function check_placement(args, ctx, pos, width, height)
    local okrect, rerr = util.require_rect(pos, width or 1, height or 1, 'placement footprint')
    if not okrect then return nil, rerr end
    local allow, ae = util.bool_arg(args.allow_unreachable, 'allow_unreachable', false)
    if allow == nil then return nil, ae end
    local reachable = util.placement_reachable(pos, width or 1, height or 1)
    if not reachable then
        if not allow then
            return nil, 'placement is not reachable by citizens; job would never be fulfilled (use allow_unreachable=true to override)'
        end
        ctx.warn('placement is not reachable by citizens; it may never be built')
    end
    return true, reachable
end

local function reveal_building(args, bld, out)
    if bld and out then
        pcall(function()
            out.reachable = util.placement_reachable(
                { x = bld.x1, y = bld.y1, z = bld.z },
                bld.x2 - bld.x1 + 1, bld.y2 - bld.y1 + 1)
        end)
        local cx, cy
        pcall(function() cx, cy = bld.centerx, bld.centery end)
        if not cx then pcall(function() cx, cy = bld.x1, bld.y1 end) end
        if cx then
            out.revealed = util.auto_reveal(args, { x = cx, y = cy, z = bld.z })
        end
    end
    return out
end

-- The game's menus only offer a building the fort has the items for. DF accepts
-- the placement anyway, then cancels it when a dwarf finds nothing to use.

local function free_items()
    local out = {}
    for _, it in ipairs(df.global.world.items.other.IN_PLAY) do
        local f = it.flags
        if not (f.forbid or f.in_job or f.in_building or f.construction or f.trader or f.garbage_collect
                or f.removed or f.dump or f.hostile or f.on_fire or f.rotten) then
            local x, y, z = dfhack.items.getPosition(it)
            if x and dfhack.maps.isTileVisible(x, y, z) then out[#out + 1] = it end
        end
    end
    return out
end

local function suits(filter, item)
    local t = item:getType()
    -- isSuitableItem lets anything through for some parts (slabs, for one)
    if filter.item_type >= 0 and t ~= filter.item_type then return false end
    -- a chosen material (build.construction material=)
    if filter.mat_type >= 0 and (item:getMaterial() ~= filter.mat_type
            or (filter.mat_index >= 0 and item:getMaterialIndex() ~= filter.mat_index)) then
        return false
    end
    if filter.has_tool_use >= 0 then
        local found = false
        for _, use in ipairs(item.subtype.tool_use) do found = found or use == filter.has_tool_use end
        if not found then return false end
    end
    if filter.flags2.non_economic and t == df.item_type.BOULDER and item:getMaterial() == 0
            and df.global.plotinfo.economic_stone[item:getMaterialIndex()] ~= 0 then
        return false
    end
    return dfhack.job.isSuitableItem(filter, t, item:getSubtype())
        and dfhack.job.isSuitableMaterial(filter, item:getMaterial(), item:getMaterialIndex(), t)
end

-- Take up to `need` suitable items out of the pool; returns how many it found.
local function take(pool, filter, need)
    local got = 0
    for i = #pool, 1, -1 do
        if got >= need then break end
        if suits(filter, pool[i]) then
            got = got + pool[i]:getStackSize()
            pool[i] = pool[#pool]
            pool[#pool] = nil
        end
    end
    return got
end

-- What a building's construction job still lacks: { filter, count } per part.
local function still_needed(b)
    local out = {}
    if b:getBuildStage() >= b:getMaxBuildStage() then return out end
    for _, job in ipairs(b.jobs) do
        if job.job_type == df.job_type.ConstructBuilding then
            for i, filter in ipairs(job.job_items.elements) do
                local need = filter.quantity
                for _, ref in ipairs(job.items) do
                    if ref.job_item_idx == i then need = need - 1 end
                end
                if need > 0 then out[#out + 1] = { filter = filter, count = need } end
            end
        end
    end
    return out
end

-- Why the fort can't supply this newly placed building, or nil. Items that
-- unfinished buildings are still waiting for are theirs.
local function shortage(bld)
    local mine = still_needed(bld)
    if #mine == 0 then return nil end
    local claims = {}
    for _, b in ipairs(df.global.world.buildings.all) do
        if b.id ~= bld.id then
            for _, claim in ipairs(still_needed(b)) do claims[#claims + 1] = claim end
        end
    end
    -- fire-safe claims first, so ordinary ones don't use up the stone they need
    table.sort(claims, function(a, b)
        return a.filter.flags2.fire_safe and not b.filter.flags2.fire_safe
    end)
    local pool = free_items()
    local promised = 0
    for _, claim in ipairs(claims) do promised = promised + take(pool, claim.filter, claim.count) end
    for _, part in ipairs(mine) do
        local got = take(pool, part.filter, part.count)
        if got < part.count then
            local kind = df.item_type[part.filter.item_type]
            local use = part.filter.has_tool_use
            local what = use >= 0 and df.tool_uses[use]:lower():gsub('_', ' ')
                or part.filter.flags2.screw and 'enormous corkscrew'
                or kind == 'PIPE_SECTION' and 'pipe section'
                or kind == 'TRAPPARTS' and 'mechanism'
                or kind and kind ~= 'NONE' and kind:lower() or
                ((part.filter.flags2.fire_safe and 'fire-safe ' or '')
                    .. 'building material (logs, blocks, bars or ordinary boulders)')
            return ('needs %d %s, %d unclaimed (%d item(s) already promised to unfinished buildings). '
                .. 'Make or gather it first, or draw it in a plan (plan.apply), which waits for items')
                :format(part.count, what, got, promised)
        end
    end
end

-- What a player would see standing in the way of a footprint.
local function in_the_way(pos, width, height)
    local out = {}
    for x = pos.x, pos.x + width - 1 do
        for y = pos.y, pos.y + height - 1 do
            local p = xyz2pos(x, y, pos.z)
            local why
            local flags = dfhack.maps.isValidTilePos(p) and dfhack.maps.getTileFlags(p)
            if not flags then why = 'off the map'
            elseif flags.hidden then why = 'unexplored'
            else
                local b = dfhack.buildings.findAtTile(p)
                local shape = df.tiletype_shape[df.tiletype.attrs[dfhack.maps.getTileType(p)].shape]
                if b then why = ('taken by %s %d'):format(df.building_type[b:getType()], b.id)
                elseif flags.flow_size > 0 then
                    why = ('%s %d/7 deep'):format(util.is_magma(flags.liquid_type) and 'magma' or 'water', flags.flow_size)
                elseif shape == 'WALL' then why = 'solid wall'
                elseif shape == 'EMPTY' then why = 'open air'
                elseif shape ~= 'FLOOR' and shape ~= 'BOULDER' and shape ~= 'PEBBLES' then
                    why = shape:lower():gsub('_', ' ')
                elseif flags.dig ~= df.tile_dig_designation.No then why = 'marked for digging'
                end
            end
            if why then
                if #out == 4 then return table.concat(out, '; ') .. '; and more' end
                out[#out + 1] = ('%d,%d,%d is %s'):format(x, y, pos.z, why)
            end
        end
    end
    if #out == 0 then return 'the tiles look clear: check the footing and what is beside them' end
    return table.concat(out, '; ')
end

-- Place a building, unless the fort lacks what it is made of.
local function construct(ctx, what, info)
    local ok, bld, berr = pcall(dfhack.buildings.constructBuilding, info)
    if not ok then return nil, 'construct ' .. what .. ' failed: ' .. tostring(bld) end
    if not bld then
        local at = info.pos or info
        local sized, _, width, height = pcall(dfhack.buildings.getCorrectSize, info.width or 1, info.height or 1,
            info.type, info.subtype or -1, info.custom or -1, info.direction or 0)
        if not sized then width, height = info.width or 1, info.height or 1 end
        return nil, ('cannot place %s: %s (%s)'):format(what, tostring(berr), in_the_way(at, width, height))
    end
    -- plan.apply hands its placements to buildingplan, which waits for items
    local why = not ctx.will_wait and shortage(bld)
    if why then
        dfhack.buildings.deconstruct(bld)
        return nil, what .. ' ' .. why
    end
    return bld
end

local function place_furnace(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local pos, e = util.pos(args); if not pos then return nil, e end
    local type_name = tostring(args.type or '')
    local subtype = df.furnace_type[type_name]
    if subtype == nil or type(subtype) ~= 'number' or subtype < 0 then
        local names = {}
        for i = df.furnace_type._first_item, df.furnace_type._last_item do
            local n = tostring(df.furnace_type[i])
            if n ~= 'NONE' and not n:match('^UNUSED') then names[#names + 1] = n end
        end
        return nil, 'unknown furnace type: ' .. type_name .. '; choices: ' .. table.concat(names, ', ')
    end
    local width; width, e = util.integer(args.width or 3, 'width', { min = 3, max = 3 }); if not width then return nil, e end
    local height; height, e = util.integer(args.height or 3, 'height', { min = 3, max = 3 }); if not height then return nil, e end
    local okreach, rerr = check_placement(args, ctx, pos, width, height)
    if not okreach then return nil, rerr end
    local bld, err = construct(ctx, 'furnace', {
        type = df.building_type.Furnace, subtype = subtype,
        pos = pos, width = width, height = height,
    })
    if not bld then return nil, err end
    local out = building_brief(bld)
    out.type_name = type_name
    out.furnace_type = type_name
    out.subtype = subtype
    out.reachable = true
    reveal_building(args, bld, out)
    return out
end

M["build.workshop"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local pos, e = util.pos(args)
    if not pos then return nil, e end
    local type_name = tostring(args.type or '')
    if type_name == 'Bowyer' then type_name = 'Bowyers' end
    local subtype = df.workshop_type[type_name]
    local custom_def = nil
    if subtype == nil or type(subtype) ~= 'number' or subtype < 0 then
        local furnace = df.furnace_type[type_name]
        if type(furnace) == 'number' and furnace >= 0 then return place_furnace(args, ctx) end
        local cdef, cerr = find_custom_workshop_def(type_name)
        if cdef then
            custom_def = cdef
            subtype = df.workshop_type.Custom
            type_name = util.utf8(tostring(cdef.name or cdef.code or type_name))
        elseif cerr and cerr:find('^ambiguous', 1, true) then
            return nil, cerr
        else
            local names = {}
            for _, enum in ipairs({ df.workshop_type, df.furnace_type }) do
                for i = enum._first_item, enum._last_item do
                    local n = tostring(enum[i])
                    if n ~= 'NONE' and n ~= 'nil' and not n:match('^UNUSED') then names[#names + 1] = n end
                end
            end
            return nil, 'unknown workshop or furnace type: ' .. type_name .. '; choices: ' .. table.concat(names, ', ')
        end
    end
    local width; width, e = util.integer(args.width or 3, 'width', { min = 1, max = 9 }); if not width then return nil, e end
    local height; height, e = util.integer(args.height or 3, 'height', { min = 1, max = 9 }); if not height then return nil, e end
    local okreach, rerr = check_placement(args, ctx, pos, width, height)
    if not okreach then return nil, rerr end
    local info = { type = df.building_type.Workshop, subtype = subtype,
        pos = pos, width = width, height = height }
    if custom_def then info.custom = custom_def.id end
    local bld, err = construct(ctx, 'workshop', info)
    if not bld then return nil, err end
    local out = building_brief(bld)
    out.type_name = type_name
    if custom_def then out.custom_code = util.utf8(tostring(custom_def.code or '')) end
    out.reachable = true
    local req_labors = util.workshop_builder_labors(type_name)
    if not req_labors and custom_def then
        req_labors = {}
        pcall(function()
            for i = 0, #custom_def.build_labors - 1 do
                local v = custom_def.build_labors[i]
                req_labors[#req_labors + 1] = tostring(df.unit_labor[v] or v)
            end
        end)
        if #req_labors == 0 then req_labors = nil end
    end
    if req_labors then
        local eligible = eligible_builder_count(req_labors)
        out.builder_labors = req_labors
        out.eligible_builders = eligible
        if eligible == 0 then
            ctx.warn('no adult citizen has any required builder labor enabled for ' .. type_name
                .. ' (' .. table.concat(req_labors, '/') .. '); this workshop blueprint will wait until one is enabled')
        end
    end
    reveal_building(args, bld, out)
    return out
end

M["build.trade_depot"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local pos, e = util.pos(args); if not pos then return nil, e end
    local width; width, e = util.integer(args.width or 5, 'width', { min = 5, max = 5 }); if not width then return nil, e end
    local height; height, e = util.integer(args.height or 5, 'height', { min = 5, max = 5 }); if not height then return nil, e end
    local okreach, rerr = check_placement(args, ctx, pos, width, height)
    if not okreach then return nil, rerr end
    local bld, err = construct(ctx, 'trade depot', {
        type = df.building_type.TradeDepot, pos = pos, width = width, height = height,
    })
    if not bld then return nil, err end
    local out = building_brief(bld)
    out.type_name = 'TradeDepot'
    out.reachable = true
    reveal_building(args, bld, out)
    return out
end

M["build.farm_plot"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local pos, e = util.pos(args)
    if not pos then return nil, e end
    local width; width, e = util.integer(args.width or 3, 'width', { min = 1, max = 10 }); if not width then return nil, e end
    local height; height, e = util.integer(args.height or 3, 'height', { min = 1, max = 10 }); if not height then return nil, e end
    local okreach, rerr = check_placement(args, ctx, pos, width, height)
    if not okreach then return nil, rerr end
    local site = util.farm_site(pos.x, pos.y, pos.z, width, height)
    local plant_idx, plant
    if args.crop then
        plant_idx, plant = util.find_plant(args.crop)
        if not plant_idx then return nil, plant end
        if not util.crop_grows(plant, site) then
            return nil, ('%s cannot grow there: %s'):format(plant.name, util.farm_advice(site))
        end
    end
    local fields = {
        room = { x = pos.x, y = pos.y, width = width, height = height, extents = util.make_extents(width, height) },
    }
    local bld, err = construct(ctx, 'farm plot', {
        type = df.building_type.FarmPlot,
        pos = pos, width = width, height = height, fields = fields,
    })
    if not bld then return nil, err end
    if plant_idx then
        for season = 0, 3 do
            if util.crop_grows(plant, site, season) then bld.plant_id[season] = plant_idx end
        end
    end
    if not next(site) then
        ctx.warn('nothing can be planted on this plot: it needs soil or muddy floor')
    elseif #util.farm_crops_at(site).with_seeds == 0 then
        ctx.warn('nothing in stock can be planted here: ' .. util.farm_advice(site))
    end
    local out = building_brief(bld)
    reveal_building(args, bld, out)
    return out
end

-- The item asked for by item_id, or the most valuable free one of a material;
-- nil when neither was asked, which leaves the choice to the dwarves.
local function chosen_item(args, btype, pos)
    if args.item_id == nil and args.material == nil then return nil end
    local id
    if args.item_id ~= nil then
        local e
        id, e = util.integer(args.item_id, 'item_id', { min = 0 })
        if not id then return nil, e end
    end
    -- what the building takes is read off a throwaway placement
    local probe = dfhack.buildings.constructBuilding({ type = btype, pos = pos, width = 1, height = 1 })
    if not probe then return nil, 'cannot place furniture here: ' .. in_the_way(pos, 1, 1) end
    local filter = probe.jobs[0].job_items.elements[0]
    local want = args.material and tostring(args.material):lower()
    local best, best_value
    for _, it in ipairs(free_items()) do
        if (not id or it.id == id) and suits(filter, it) then
            local mat = want and dfhack.matinfo.decode(it)
            if not want or mat and mat:toString():lower():find(want, 1, true) then
                local value = dfhack.items.getValue(it)
                if not best or value > best_value then best, best_value = it, value end
            end
        end
    end
    dfhack.buildings.deconstruct(probe)
    if not best then
        return nil, id and ('item %d is not a free item this building can use (forbidden, in use, or the wrong kind)'):format(id)
            or ('no free item of that kind is made of "%s"'):format(want)
    end
    return best
end

-- count= pieces on the free floor inside a zone, row by row. Returns what was
-- placed, and why it stopped early if it did.
local function fill_zone(args, ctx)
    local id, ie = util.integer(args.zone_id, 'zone_id', { min = 0 })
    if not id then return nil, ie end
    local count, ce = util.integer(args.count or 1, 'count', { min = 1, max = 100 })
    if not count then return nil, ce end
    if args.x or args.y or args.z or args.item_id then return nil, 'zone_id picks the tiles: leave out x, y, z and item_id' end
    local zone = df.building.find(id)
    if not zone or zone:getType() ~= df.building_type.Civzone then return nil, 'no zone with id ' .. id end
    local placed, why = {}, nil
    for y = zone.y1, zone.y2 do
        for x = zone.x1, zone.x2 do
            local tt = dfhack.maps.getTileType(x, y, zone.z)
            local floor = tt and df.tiletype_shape.attrs[df.tiletype.attrs[tt].shape].basic_shape
                == df.tiletype_shape_basic.Floor
            local _, occupancy = dfhack.maps.getTileFlags(x, y, zone.z)
            if #placed < count and not why and floor and occupancy.building == 0
                    and dfhack.buildings.containsTile(zone, x, y) then
                local row, err = M["build.furniture"]({ type = args.type, material = args.material,
                    x = x, y = y, z = zone.z }, ctx)
                if row then placed[#placed + 1] = { id = row.id, x = x, y = y, z = zone.z }
                else why = err end
            end
        end
    end
    if #placed == 0 then return nil, why or ('zone %d has no free floor'):format(id) end
    if #placed < count then ctx.warn(('placed %d of %d: %s'):format(#placed, count, why or 'no more free floor in the zone')) end
    return { zone_id = id, placed = placed }
end

M["build.furniture"] = function(args, ctx)
    if tostring(args.type or ''):lower() == 'well' then return M["build.well"](args, ctx) end
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    if args.zone_id ~= nil then return fill_zone(args, ctx) end
    if args.count ~= nil then return nil, 'count= needs zone_id=, the zone to fill' end
    local pos, e = util.pos(args)
    if not pos then return nil, e end
    local type_name = tostring(args.type or '')
    type_name = ({ Chest = 'Box', Coffer = 'Box' })[type_name] or type_name
    if not FURNITURE[type_name] then
        return nil, 'unknown/unsupported furniture type: ' .. type_name .. '; choices: ' .. table.concat(util.sorted_keys(FURNITURE), ', ')
    end
    local btype = df.building_type[type_name]
    if btype == nil then return nil, 'building type not available: ' .. type_name end
    local okreach, rerr = check_placement(args, ctx, pos, 1, 1)
    if not okreach then return nil, rerr end
    if type_name == 'Statue' then
        local lost = require('dfctl.ops.secure')._cuts(pos)
        if lost then
            return nil, ('a statue blocks the way: at %d,%d,%d it would cut off %d,%d,%d. Put it against a wall'):format(
                pos.x, pos.y, pos.z, lost.x, lost.y, lost.z)
        end
    end
    local item, ie = chosen_item(args, btype, pos)
    if ie then return nil, ie end
    local bld, err = construct(ctx, 'furniture', {
        type = btype, pos = pos, width = 1, height = 1, items = item and { item } or nil,
    })
    if not bld then return nil, err end
    local out = building_brief(bld)
    if item then
        out.item_id, out.item = item.id, dfhack.items.getDescription(item, 0, true)
    end
    out.type_name = type_name
    reveal_building(args, bld, out)
    return out
end

M["build.construction"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local pos, e = util.pos(args)
    if not pos then return nil, e end
    local type_name = tostring(args.type or args.kind or '')
    local subtype = df.construction_type[type_name]
    if subtype == nil or type(subtype) ~= 'number' or subtype < 0 then
        return nil, 'unknown construction type: ' .. type_name .. '; choices: Wall, Floor, Ramp, UpStair, DownStair, UpDownStair, Fortification, ReinforcedWall'
    end
    -- material= picks what it is built of; for a reinforced wall, the metal of the bar.
    -- That bar defaults to iron, so a dwarf can't take steel or silver unasked.
    local reinforced = type_name == 'ReinforcedWall'
    local material = args.material ~= nil and tostring(args.material) or (reinforced and 'IRON') or nil
    local filters
    if material then
        local info = dfhack.matinfo.find(material) or dfhack.matinfo.find('INORGANIC:' .. material)
        if not info then return nil, 'unknown material: ' .. material .. ' (e.g. IRON, GRANITE, PLANT:OAK:WOOD)' end
        if reinforced and not info.material.flags.IS_METAL then
            return nil, 'a reinforced wall takes a metal bar: ' .. material .. ' is not a metal'
        end
        filters = dfhack.buildings.getFiltersByType({}, df.building_type.Construction, subtype, -1)
        for _, f in ipairs(filters) do
            if not reinforced or f.item_type == df.item_type.BAR then
                f.mat_type, f.mat_index = info.type, info.index
            end
        end
    end
    local okreach, rerr = check_placement(args, ctx, pos, 1, 1)
    if not okreach then return nil, rerr end
    local bld, err = construct(ctx, 'construction', {
        type = df.building_type.Construction, subtype = subtype,
        pos = pos, width = 1, height = 1, filters = filters,
    })
    if not bld then return nil, material and (err .. '; only ' .. material .. ' was allowed') or err end
    local out = building_brief(bld)
    out.type_name = type_name
    out.material = material
    reveal_building(args, bld, out)
    return out
end

-- The most valuable free item for each part of an unbuilt building that a dwarf
-- at `from` can walk to, or nil unless every part has one. A well's value is what
-- its parts are worth, and a player picks them when placing it.
local function best_parts(bld, from)
    local pool, parts = free_items(), {}
    for _, need in ipairs(still_needed(bld)) do
        local best, best_value, at
        for i, it in ipairs(pool) do
            local x, y, z = dfhack.items.getPosition(it)
            if not it.flags.owned and suits(need.filter, it)
                    and (it:getType() ~= df.item_type.BUCKET or #dfhack.items.getContainedItems(it) == 0) then
                local value = dfhack.items.getValue(it)
                if (not best or value > best_value) and dfhack.maps.canWalkBetween(xyz2pos(x, y, z), from) then
                    best, best_value, at = it, value, i
                end
            end
        end
        if not best then return nil end
        table.remove(pool, at)
        parts[#parts + 1] = best
    end
    return parts
end

-- A well hangs over a hole: open space beside a floor, with water somewhere below.
M["build.well"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local pos, e = util.pos(args); if not pos then return nil, e end
    local oktile, terr = util.require_tile(pos, 'tile')
    if not oktile then return nil, terr end
    local flags = dfhack.maps.getTileFlags(pos)
    if flags.hidden then return nil, 'that tile is unexplored' end
    local shape = df.tiletype_shape[df.tiletype.attrs[dfhack.maps.getTileType(pos)].shape]
    if (shape ~= 'EMPTY' and shape ~= 'RAMP_TOP') or flags.flow_size > 0 then
        return nil, ('a well goes on open space over water, and this tile is %s. Open a hole first: '
            .. 'designate.rect mode=channel on the floor tile'):format(
            flags.flow_size > 0 and 'under water' or shape:lower():gsub('_', ' '))
    end
    local beside = false
    for _, d in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
        local tt = dfhack.maps.getTileType(pos.x + d[1], pos.y + d[2], pos.z)
        if tt and df.tiletype_shape[df.tiletype.attrs[tt].shape] == 'FLOOR' then
            beside = beside or xyz2pos(pos.x + d[1], pos.y + d[2], pos.z)
        end
    end
    if not beside then return nil, 'a well needs a floor next to it (north, south, east or west)' end
    local water = water_below(pos)
    if water.why == 'magma' then return nil, ('there is magma below, at z=%d'):format(water.z) end
    local okreach, reacherr = check_placement(args, ctx, pos, 1, 1)
    if not okreach then return nil, reacherr end
    local info = { type = df.building_type.Well, pos = pos, width = 1, height = 1 }
    local bld, err = construct(ctx, 'well', info)
    if not bld then return nil, err end
    local parts = best_parts(bld, beside)
    if parts then
        dfhack.buildings.deconstruct(bld)
        info.items = parts
        bld, err = construct(ctx, 'well', info)
        if not bld then return nil, err end
    end
    local out = building_brief(bld)
    if parts then
        out.parts = {}
        for _, it in ipairs(parts) do
            out.parts[#out.parts + 1] = { item_id = it.id, item = dfhack.items.getDescription(it, 0, true) }
        end
    end
    if not water.found then
        ctx.warn(('no water to draw: the shaft meets %s at z=%d'):format(water.why, water.z))
    else
        if water.depth < 3 then ctx.warn(('the water below is only %d/7 deep: the well may run dry'):format(water.depth)) end
        if water.salt then ctx.warn('the water below is salt water: dwarves cannot drink it') end
        if water.stagnant then ctx.warn('the water below is stagnant: wounds washed with it may get infected') end
    end
    reveal_building(args, bld, out)
    return out
end

M["build.screw_pump"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local input, e = util.pos(args); if not input then return nil, e end
    local side = tostring(args.from or ''):lower()
    local d = PUMP_FROM[side]
    if not d then
        return nil, 'from must say which side the pump draws from: ' .. table.concat(util.sorted_keys(PUMP_FROM), ', ')
    end
    local t = pump_tiles(input, side)
    local corner = { x = math.min(t.input.x, t.output.x), y = math.min(t.input.y, t.output.y), z = input.z }
    local width, height = d.dx ~= 0 and 2 or 1, d.dy ~= 0 and 2 or 1
    local okrect, rerr = util.require_rect(corner, width, height, 'pump footprint')
    if not okrect then return nil, rerr end
    -- only the input tile matters: the builder and later the operator stand there
    local okreach, reacherr = check_placement(args, ctx, t.input, 1, 1)
    if not okreach then return nil, reacherr end
    local bld, err = construct(ctx, 'screw pump', {
        type = df.building_type.ScrewPump, direction = df.screw_pump_direction[d.dir],
        pos = corner, width = width, height = height,
    })
    if not bld then return nil, err end
    local out = building_brief(bld)
    for _, problem in ipairs(pump_problems(out)) do ctx.warn(problem) end
    reveal_building(args, bld, out)
    return out
end

-- The "Start Pump Manually" box. Ticking and unticking it change only this field
-- (compared against the click); the game then adds or drops the Operate Pump job.
M["build.pump"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local id, e = util.integer(args.id, 'id', { min = 0 }); if not id then return nil, e end
    if args.manual == nil then return nil, 'manual=true (start pumping by hand) or manual=false (stop) is required' end
    local manual, me = util.bool_arg(args.manual, 'manual')
    if manual == nil then return nil, me end
    local b = find_building(id)
    if not b then return nil, 'no building with id ' .. id end
    if b:getType() ~= df.building_type.ScrewPump then return nil, 'building ' .. id .. ' is not a screw pump' end
    if b:getBuildStage() < b:getMaxBuildStage() then return nil, 'the pump is not fully built yet' end
    local before = b.pump_manually
    b.pump_manually = manual
    local out = building_brief(b)
    out.was_manual = before
    if manual then
        for _, problem in ipairs(pump_problems(out)) do ctx.warn(problem) end
        ctx.warn('it pumps until manual=false. The water must have somewhere to go: watch the outlet and the levels below it')
    end
    reveal_building(args, b, out)
    return out
end

M["build.rename"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local id, e = util.integer(args.id, 'id', { min = 0 }); if not id then return nil, e end
    local name, ne = util.str(args.name, 'name', { minlen = 1, maxlen = 80 }); if not name then return nil, ne end
    local b = find_building(id)
    if not b then return nil, 'no building with id ' .. id end
    local before = b.name ~= '' and util.utf8(tostring(b.name)) or nil
    b.name = name
    return { id = id, type = tostring(df.building_type[b:getType()]), before = before, after = util.utf8(tostring(b.name)) }
end

M["build.bridge"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local pos, e = util.pos(args); if not pos then return nil, e end
    local width; width, e = util.integer(args.width or 3, 'width', { min = 1, max = 31 }); if not width then return nil, e end
    local height; height, e = util.integer(args.height or 1, 'height', { min = 1, max = 31 }); if not height then return nil, e end
    local dir_arg = tostring(args.direction or 'up'):lower()
    local dirmap = {
        up = 'Up', north = 'Up', n = 'Up',
        right = 'Right', east = 'Right', e = 'Right',
        down = 'Down', south = 'Down', s = 'Down',
        left = 'Left', west = 'Left', w = 'Left',
        retracting = 'Retracting', retract = 'Retracting',
    }
    local dname = dirmap[dir_arg]
    if not dname then return nil, 'direction must be up/north, right/east, down/south, left/west, or retracting' end
    local direction = df.building_bridgest.T_direction[dname]
    if direction == nil then return nil, 'bridge direction enum unavailable: ' .. dname end
    local okreach, rerr = check_placement(args, ctx, pos, width, height)
    if not okreach then return nil, rerr end
    local bld, err = construct(ctx, 'bridge', {
        type = df.building_type.Bridge, pos = pos, width = width, height = height, direction = direction,
    })
    if not bld then return nil, err end
    local out = building_brief(bld)
    out.type_name = 'Bridge'
    out.direction_name = dname
    reveal_building(args, bld, out)
    return out
end

M["build.trap"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local pos, e = util.pos(args); if not pos then return nil, e end
    local tname = tostring(args.type or 'Lever')
    local subtype = df.trap_type[tname]
    if subtype == nil or type(subtype) ~= 'number' then
        return nil, 'unknown trap type: ' .. tname .. ' (choices: Lever, StoneFallTrap, WeaponTrap, PressurePlate, CageTrap)'
    end
    if tname == 'WeaponTrap' then
        return nil, 'WeaponTrap placement not implemented yet (needs weapon filter selection)'
    end
    local okreach, rerr = check_placement(args, ctx, pos, 1, 1)
    if not okreach then return nil, rerr end
    local bld, err = construct(ctx, 'trap', {
        type = df.building_type.Trap, subtype = subtype, pos = pos, width = 1, height = 1,
    })
    if not bld then return nil, err end
    local out = building_brief(bld)
    out.type_name = tname
    if tname == 'Lever' and args.name then
        bld.name = tostring(args.name)
        out.name = util.utf8(tostring(bld.name))
    end
    reveal_building(args, bld, out)
    return out
end

M["build.pull_lever"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local id, e = util.integer(args.id, 'id', { min = 0 }); if not id then return nil, e end
    local b = find_building(id)
    if not b then return nil, 'no building with id ' .. id end
    if b:getType() ~= df.building_type.Trap or b.trap_type ~= df.trap_type.Lever then
        return nil, 'building is not a lever'
    end
    local now = util.bool(args.now, false)
    if now == nil then return nil, 'now must be boolean' end
    local secure = require('dfctl.ops.secure')
    local force, risk, oe = secure._override(args)
    if force == nil then return nil, oe end
    local states = secure._bridge_states(b)
    local want
    if #states > 0 then
        if args.to ~= 'raise' and args.to ~= 'lower' then return nil, 'this lever works a bridge: say to=raise or to=lower' end
        want = args.to == 'raise'
        local there = 0
        for _, s in ipairs(states) do
            if s.will_be_raised == want then there = there + 1 end
        end
        if there == #states then
            local moving = false
            for _, s in ipairs(states) do moving = moving or s.raised_now ~= want end
            return { lever_id = id, bridges = states, queued = false,
                note = moving and ('a pull already under way will ' .. args.to .. ' it') or ('already ' .. (want and 'raised' or 'lowered')) }
        end
        if there > 0 then return nil, 'the bridges on this lever are in different states: one pull cannot put them all ' .. args.to end
        if not want and not force and #secure._hostiles() > 0 then
            return nil, 'enemies are in sight: lowering opens the way to them. force=true if you mean it'
        end
    elseif args.to ~= nil then
        return nil, 'this lever works no bridge: leave out to='
    end
    local effect = secure._pull(b)
    if want ~= false and effect.raises and effect.at_risk > 0 and not (force and risk == effect.at_risk) then
        local why = {}
        if #effect.on_or_beside > 0 then why[#why + 1] = 'on or beside the bridge: ' .. table.concat(effect.on_or_beside, ', ') end
        if #effect.shut_out > 0 then why[#why + 1] = 'shut away from this lever: ' .. table.concat(effect.shut_out, ', ') end
        return nil, 'raising now would endanger units; ' .. table.concat(why, '; ') .. '. '
            .. (force and 'risk_units does not match: count each unit listed once. ' or '')
            .. 'Wait or move them. Only to accept losing them: force=true risk_units=N, N the number of units listed'
    end
    local ref = df.general_ref_building_holderst:new()
    ref.building_id = b.id
    local job = df.job:new()
    job.job_type = df.job_type.PullLever
    job.pos = { x = b.centerx, y = b.centery, z = b.z }
    job.flags.do_now = now
    job.general_refs:insert('#', ref)
    b.jobs:insert('#', job)
    dfhack.job.linkIntoWorld(job, true)
    dfhack.job.checkBuildingsNow()
    local out = {
        lever_id = id,
        bridges = #states > 0 and secure._bridge_states(b) or nil,
        name = b.name ~= '' and util.utf8(tostring(b.name)) or nil,
        state = b.state,
        now = now,
        job_id = job.id,
        queued = job.id ~= nil and job.id ~= -1,
        nearest = effect.nearest,   -- the game picks who pulls; usually someone close
    }
    pcall(function() out.revealed = util.auto_reveal(args, { x = b.centerx, y = b.centery, z = b.z }) end)
    return out
end

-- Queue the job that links a lever to a bridge, door or gate. The link is not made
-- here: a dwarf must fetch two mechanisms, fit one at the target and one at the
-- lever. Until that job is done the lever does nothing.
M["build.link_lever"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local lever_id, e = util.integer(args.lever_id or args.lever, 'lever_id', { min = 0 }); if not lever_id then return nil, e end
    local target_id, e2 = util.integer(args.target_id or args.target, 'target_id', { min = 0 }); if not target_id then return nil, e2 end
    if lever_id == target_id then return nil, 'lever and target must be different buildings' end
    local lever = find_building(lever_id)
    if not lever then return nil, 'no building with id ' .. lever_id end
    if lever:getType() ~= df.building_type.Trap or lever.trap_type ~= df.trap_type.Lever then
        return nil, 'building ' .. lever_id .. ' is not a lever'
    end
    local target = find_building(target_id)
    if not target then return nil, 'no building with id ' .. target_id end
    local ttype = target:getType()
    local linkable = { Bridge = true, Door = true, Hatch = true, Floodgate = true, GrateWall = true, GrateFloor = true, Cage = true }
    local tname = tostring(df.building_type[ttype])
    if not linkable[tname] then
        return nil, 'target building type is not linkable: ' .. tname
    end
    local function is_built(x) return x:getBuildStage() >= x:getMaxBuildStage() end
    if not is_built(lever) then return nil, 'lever must be fully built before linking' end
    if not is_built(target) then return nil, 'target must be fully built before linking' end
    for _, j in ipairs(lever.jobs) do
        if j.job_type == df.job_type.LinkBuildingToTrigger then
            local ref = dfhack.job.getGeneralRef(j, df.general_ref_type.BUILDING_TRIGGERTARGET)
            if ref and ref.building_id == target.id then return nil, 'a job to link these is already queued' end
        end
    end
    local mechanisms = {}
    for _, it in ipairs(df.global.world.items.other.TRAPPARTS) do
        local f = it.flags
        if not (f.forbid or f.in_job or f.dump or f.construction or f.in_building or f.trader or f.removed) then
            mechanisms[#mechanisms + 1] = it
        end
    end
    if #mechanisms < 2 then
        return nil, ('linking needs 2 available mechanisms; found %d (craft mechanisms at a Mechanic\'s workshop)'):format(#mechanisms)
    end
    -- the job the lever's own "link" button queues: a dwarf carries the mechanisms over
    -- The game's own shape for this job: held by the lever, pointing at the target,
    -- with one mechanism attached for each end.
    local job = df.job:new()
    job.job_type = df.job_type.LinkBuildingToTrigger
    job.pos = { x = target.centerx, y = target.centery, z = target.z }
    job.general_refs:insert('#', { new = df.general_ref_building_triggertargetst, building_id = target.id })
    job.general_refs:insert('#', { new = df.general_ref_building_holderst, building_id = lever.id })
    lever.jobs:insert('#', job)
    dfhack.job.linkIntoWorld(job, true)
    local roles = { df.job_role_type.LinkToTarget, df.job_role_type.LinkToTrigger }
    for i, role in ipairs(roles) do
        if not dfhack.job.attachJobItem(job, mechanisms[i], role, -1, -1) then
            dfhack.job.removeJob(job)
            return nil, 'could not assign a mechanism to the link job'
        end
    end
    dfhack.job.checkBuildingsNow()
    local out = {
        lever_id = lever.id,
        lever_name = lever.name ~= '' and util.utf8(tostring(lever.name)) or nil,
        target_id = target.id,
        target_type = tname,
        job_id = job.id,
        queued = true,
    }
    pcall(function() out.revealed = util.auto_reveal(args, { x = lever.centerx, y = lever.centery, z = lever.z }) end)
    return out
end

M["build.lock_door"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local id, e = util.integer(args.id, 'id', { min = 0 }); if not id then return nil, e end
    local b = find_building(id)
    if not b then return nil, 'no building with id ' .. id end
    local t = b:getType()
    if t ~= df.building_type.Door and t ~= df.building_type.Hatch then
        return nil, 'building is not a door or hatch: ' .. tostring(df.building_type[t])
    end
    local want = util.bool(args.locked, true)
    if want == nil then return nil, 'locked must be boolean' end
    local before = {
        locked = b.door_flags.forbidden == true,
        closed = b.door_flags.closed == true,
    }
    b.door_flags.forbidden = want
    if want then b.door_flags.closed = true end
    df.global.world.reindex_pathfinding = true
    local out = {
        id = id,
        type = tostring(df.building_type[t]),
        locked = b.door_flags.forbidden == true,
        closed = b.door_flags.closed == true,
        before = before,
    }
    pcall(function()
        out.revealed = util.auto_reveal(args, { x = b.centerx, y = b.centery, z = b.z })
    end)
    return out
end

-- Set what a farm plot grows. plant_id[0..3] is the crop for each season, -1 for
-- fallow. Only crops the game's own menu would offer for this ground are accepted.
M["build.farm_set_crop"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local id, e = util.integer(args.id, 'id', { min = 0 }); if not id then return nil, e end
    local b = find_building(id)
    if not b then return nil, 'no building with id ' .. id end
    if b:getType() ~= df.building_type.FarmPlot then
        return nil, 'building is not a farm plot: ' .. tostring(df.building_type[b:getType()])
    end
    local season_arg = args.season
    local seasons = {}
    if season_arg == nil or tostring(season_arg):lower() == 'all' then
        seasons = { 0, 1, 2, 3 }
    else
        local map = { spring = 0, summer = 1, autumn = 2, fall = 2, winter = 3 }
        if type(season_arg) == 'string' and map[season_arg:lower()] then
            seasons = { map[season_arg:lower()] }
        else
            local n = tonumber(season_arg)
            if not n or n < 0 or n > 3 or n ~= math.floor(n) then
                return nil, 'season must be 0..3, spring/summer/autumn/winter, or all'
            end
            seasons = { n }
        end
    end
    if args.crop == nil then
        return nil, 'crop is required (plant id/name, or "none" to clear)'
    end
    local plant_idx, plant, skipped = -1, nil, {}
    local names = { 'spring', 'summer', 'autumn', 'winter' }
    if tostring(args.crop):lower() ~= 'none' and tostring(args.crop):lower() ~= 'clear' then
        plant_idx, plant = util.find_plant(args.crop)
        if not plant_idx then return nil, plant end
        -- only what the game's own menu would offer
        local site = util.farm_site(b.x1, b.y1, b.z, b.x2 - b.x1 + 1, b.y2 - b.y1 + 1)
        if not util.crop_grows(plant, site) then
            return nil, ('%s cannot grow on plot %d: %s'):format(plant.name, id, util.farm_advice(site))
        end
        local allowed = {}
        for _, season in ipairs(seasons) do
            if util.crop_grows(plant, site, season) then allowed[#allowed + 1] = season
            else skipped[#skipped + 1] = names[season + 1] end
        end
        if #allowed == 0 then
            return nil, ('%s is not planted in %s'):format(plant.name, table.concat(skipped, ', '))
        end
        seasons = allowed
    end
    for _, season in ipairs(seasons) do
        b.plant_id[season] = plant_idx
    end
    local crops, ids = farm_crops(b)
    local out = {
        id = id, crop = plant_idx >= 0 and plant_name(plant_idx) or nil,
        seasons = seasons, season_names = (function()
            local out = {}
            for _, s in ipairs(seasons) do out[#out + 1] = names[s + 1] end
            return out
        end)(),
        crops_by_season = { spring = crops[1], summer = crops[2], autumn = crops[3], winter = crops[4] },
        plant_ids = ids,
        not_in_season = #skipped > 0 and skipped or nil,
    }
    reveal_building(args, b, out)
    return out
end

M["build.list"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local filter = args.type
    if filter ~= nil and df.building_type[tostring(filter)] == nil then
        return nil, 'unknown building type filter: ' .. tostring(filter)
    end
    local limit, le = util.integer(args.limit or 200, 'limit', { min = 1, max = 1000 })
    if not limit then return nil, le end
    local out = {}
    local all = df.global.world.buildings.all
    for i = 0, #all - 1 do
        local b = all[i]
        if b then
            local brief = building_brief(b)
            if not filter or brief.type == filter then
                out[#out + 1] = brief
            end
        end
    end
    table.sort(out, function(a, b) return a.id < b.id end)
    local total = #out
    if total > limit then
        for i = total, limit + 1, -1 do out[i] = nil end
        ctx.warn(('only the %d oldest of %d buildings are listed: filter with type= (e.g. type=Bridge) or raise limit= (to 1000)')
            :format(limit, total))
    end
    return { count = total, returned = #out, buildings = out }
end

M["build.remove"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local id, e = util.integer(args.id, 'id', { min = 0 }); if not id then return nil, e end
    local b = find_building(id)
    if not b then return nil, 'no building with id ' .. id end
    local btype = b:getType()
    local ok, destroyed = pcall(dfhack.buildings.deconstruct, b)
    if not ok then return nil, 'remove failed: ' .. tostring(destroyed) end
    local still = find_building(id)
    local marked = false
    if still then pcall(function() marked = dfhack.buildings.markedForRemoval(still) end) end
    return {
        id = id,
        type = tostring(df.building_type[btype]),
        removed = still == nil,
        queued = still ~= nil and destroyed ~= false,
        marked_for_removal = marked,
        mode = still == nil and 'deconstructed' or 'deconstruction_job',
    }
end

-- The item box of a pedestal or display case, with what the game checks there.
M["build.display"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local id, e = util.integer(args.id, 'id', { min = 0 }); if not id then return nil, e end
    local b = find_building(id)
    if not b or not df.building_display_furniturest:is_instance(b) then
        return nil, 'building ' .. id .. ' is not a pedestal or display case (build.list type=DisplayFurniture)'
    end
    if b:getBuildStage() < b:getMaxBuildStage() then return nil, 'building ' .. id .. ' is not built yet' end
    local item_id; item_id, e = util.integer(args.item_id, 'item_id', { min = 0 })
    if not item_id then return nil, e end
    local item = df.item.find(item_id)
    if not item then return nil, 'no item with id ' .. item_id end
    local on, eo = util.bool_arg(args.assigned, 'assigned', true)
    if on == nil then return nil, eo end
    local f = item.flags
    local current = dfhack.items.getGeneralRef(item, df.general_ref_type.BUILDING_DISPLAY_FURNITURE)
    current = current and current.building_id
    if on then
        if f.removed or f.trader or f.owned or f.construction or f.hostile or f.garbage_collect then
            return nil, 'item ' .. item_id .. ' cannot be displayed: it is owned, a trader\'s, built in or gone'
        end
        -- loose in the fort or in a bin; a built-in or worn item is not offered
        if (f.in_building and current == nil) or (f.in_inventory and not dfhack.items.getContainer(item)) then
            return nil, 'item ' .. item_id .. ' is in use (built into something, carried or worn)'
        end
        local x, y, z = dfhack.items.getPosition(item)
        if not x or not dfhack.maps.isTileVisible(x, y, z) then return nil, 'item ' .. item_id .. ' is not in sight' end
    elseif current ~= id then
        return nil, 'item ' .. item_id .. ' is not assigned to building ' .. id
    end
    if current == id and on then return { id = id, item_id = item_id, assigned = true, changed = false } end
    -- take it off wherever it is now, as the game's own list does
    if f.in_job then
        local ref = dfhack.items.getSpecificRef(item, df.specific_ref_type.JOB)
        if ref then
            if ref.data.job.job_type ~= df.job_type.PutItemOnDisplay then
                return nil, 'item ' .. item_id .. ' is being used by a job; try again later'
            end
            dfhack.job.removeJob(ref.data.job)
        end
    end
    for i = #item.general_refs - 1, 0, -1 do
        local ref = item.general_refs[i]
        if df.general_ref_building_display_furniturest:is_instance(ref) then
            local old = df.building.find(ref.building_id)
            if old then
                for j = #old.displayed_items - 1, 0, -1 do
                    if old.displayed_items[j] == item_id then
                        old.displayed_items:erase(j)
                        f.in_building = false
                    end
                end
            end
            item.general_refs:erase(i)
            ref:delete()
        end
    end
    if on then
        local ref = df.new(df.general_ref_building_display_furniturest)
        ref.building_id = id
        item.general_refs:insert('#', ref)
        b.displayed_items:insert('#', item_id)
        f.forbid = false
        f.in_building = false
    end
    return { id = id, item_id = item_id, assigned = on, changed = true,
             next_step = on and 'a dwarf carries it over as time passes' or nil }
end

M._meta = {
    ["build.display"] = { read = false, description = "Assign an item (e.g. an artifact) to a built pedestal or display case (DisplayFurniture), or take it off with assigned=false; a dwarf hauls it", params = { "id", "item_id", "assigned=true" } },
    ["build.workshop"] = { read = false, description = "Place a workshop or furnace (WoodFurnace, Smelter, Kiln...; furnaces are 3x3 and need fire-safe material); player construction job needing a builder. Like every build placement, refused unless its materials are free", params = { "type", "x", "y", "z", "width=3", "height=3", "allow_unreachable" } },
    ["build.farm_plot"] = { read = false, description = "Place a farm plot rectangle; optional crop sets all seasons (e.g. \"plump helmet\")", params = { "x", "y", "z", "width=3", "height=3", "crop", "allow_unreachable" } },
    ["build.trade_depot"] = { read = false, description = "Place a 5x5 trade depot (requires 3 building materials); player construction job", params = { "x", "y", "z", "width=5", "height=5", "allow_unreachable" } },
    ["build.farm_set_crop"] = { read = false, description = "Set a farm plot's crop for all seasons or one season (spring/summer/autumn/winter; crop=\"none\" clears)", params = { "id", "crop", "season=all" } },
    ["build.lock_door"] = { read = false, description = "Instantly lock/unlock a door or hatch (no dwarf needed); lock closes the door; returns before/after lock state", params = { "id", "locked=true" } },
    ["build.well"] = { read = false, description = "Place a well (needs an empty bucket, a chain or rope, a block and a mechanism) on an open tile beside a floor, with water straight below; channel the floor tile first. The reply says what water it found", params = { "x", "y", "z", "allow_unreachable" } },
    ["build.screw_pump"] = { read = false, description = "Place a screw pump (needs a block, an enormous corkscrew and a pipe section). x,y,z is the input tile, where the operator stands; from= is the side it draws from. It lifts water from one level down beside the input and pours it beside the output; the reply names those tiles", params = { "x", "y", "z", "from=north|south|east|west", "allow_unreachable" } },
    ["build.pump"] = { read = false, description = "Tick or untick a built screw pump's Start Pump Manually box; a dwarf then operates it until manual=false. Plan where the water goes first", params = { "id", "manual=true|false" } },
    ["build.rename"] = { read = false, description = "Rename a building (e.g. name levers and drawbridges clearly)", params = { "id", "name" } },
    ["build.bridge"] = { read = false, description = "Place a drawbridge (requires building material job); set width/height/direction (up/north, right/east, down/south, left/west, retracting)", params = { "x", "y", "z", "width=3", "height=1", "direction=up", "allow_unreachable" } },
    ["build.trap"] = { read = false, description = "Place a trap or lever (Lever, StoneFallTrap, PressurePlate, CageTrap); lever accepts name", params = { "type=StoneFallTrap|Lever|...", "x", "y", "z", "name", "allow_unreachable" } },
    ["build.pull_lever"] = { read = false, description = "Queue a player Pull Lever job for a lever (now=true sets high priority do_now); no instant cheat. For a lever that works a bridge, say to=raise or to=lower: nothing is pulled if it is already so. Refused if raising would crush or shut out anyone (override: force=true risk_units=N, N the units listed), or lowering while enemies are in sight (force=true)", params = { "id", "to=raise|lower", "now=false", "force=false", "risk_units=N" } },
    ["build.link_lever"] = { read = false, description = "Queue the job linking a built lever to a built target (Bridge/Door/Hatch/Floodgate/Grate/Cage); a dwarf carries 2 mechanisms over", params = { "lever_id", "target_id", "lever", "target" } },
    ["build.furniture"] = { read = false, description = "Place furniture/doors (needs a free item of that kind). item_id places that one; material=platinum places the most valuable free one of it. zone_id=N count=K fills free floor in that zone, e.g. beds in a dormitory", params = { "type", "x", "y", "z", "item_id", "material", "zone_id", "count", "allow_unreachable" } },
    ["build.construction"] = { read = false, description = "Place a construction (Wall, Floor, Ramp, stairs, Fortification, ReinforcedWall); creates a player construction job. material= what to build it of; for ReinforcedWall (2 blocks or boulders + 1 bar) it is the bar's metal, default IRON", params = { "type", "x", "y", "z", "kind", "material", "allow_unreachable" } },
    ["build.list"] = { read = true, description = "List buildings with stage, size, job count; farm plots include crops/plant_ids", params = { "type", "limit" } },
    ["build.remove"] = { read = false, description = "Remove/deconstruct a building (immediate if unbuilt, otherwise queues a player removal job)", params = { "id" } },
}

return M
