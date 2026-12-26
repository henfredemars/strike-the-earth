local util = require('dfctl.util')
local M = {}

local function enum_name(e, v)
    if v == nil then return nil end
    local ok, s = pcall(function() return e[v] end)
    if ok and type(s) == 'string' then return s end
    return tostring(v)
end

local function tile_info(pos)
    local tt = dfhack.maps.getTileType(pos)
    local attrs = df.tiletype.attrs[tt]
    local flags = dfhack.maps.getTileFlags(pos)
    local shape = attrs and attrs.shape or nil
    local material = attrs and attrs.material or nil
    local dig_priority = nil
    pcall(function()
        local blk = dfhack.maps.getTileBlock(pos)
        if blk then
            for i = 0, #blk.block_events - 1 do
                local ev = blk.block_events[i]
                if ev and ev:getType() == df.block_square_event_type.designation_priority then
                    local v = ev.priority[pos.x % 16][pos.y % 16]
                    if v and v > 0 then dig_priority = v / 1000 end
                end
            end
        end
    end)
    return {
        dig_priority = dig_priority,
        type_id = tt,
        type = enum_name(df.tiletype, tt),
        shape = enum_name(df.tiletype_shape, shape),
        material = enum_name(df.tiletype_material, material),
        special = enum_name(df.tiletype_special, attrs and attrs.special),
        variant = enum_name(df.tiletype_variant, attrs and attrs.variant),
        hidden = flags.hidden,
        dig = enum_name(df.tile_dig_designation, flags.dig),
        smooth = flags.smooth,
        traffic = enum_name(df.tile_traffic, flags.traffic),
        outside = flags.outside,
        subterranean = flags.subterranean,
        light = flags.light,
        flow_size = flags.flow_size,
        liquid_type = flags.liquid_type,
        water_stagnant = flags.water_stagnant,
        water_salt = flags.water_salt,
    }
end

local function classify(info)
    local shape = info.shape or ''
    local mat = info.material or ''
    if shape == 'TRUNK_BRANCH' or shape == 'BRANCH' or shape == 'TWIG' or mat == 'TREE' then return 'tree' end
    if shape == 'SAPLING' then return 'sapling' end
    if shape == 'SHRUB' then return 'shrub' end
    if shape == 'WALL' then return 'wall' end
    if shape == 'FLOOR' then return 'floor' end
    if shape == 'RAMP' or shape == 'RAMP_TOP' then return 'ramp' end
    if shape == 'STAIR_UP' or shape == 'STAIR_DOWN' or shape == 'STAIR_UPDOWN' then return 'stairs' end
    if shape == 'FORTIFICATION' then return 'fortification' end
    if shape == 'BOULDER' then return 'boulder' end
    if mat == 'SOIL' then return 'soil' end
    if mat == 'STONE' then return 'stone' end
    if mat == 'MINERAL' then return 'mineral' end
    if shape == 'EMPTY' then return 'open' end
    return 'other'
end

local function bounds_from_args(args)
    if args.pos then
        local p, e = util.pos(args)
        if not p then return nil, e end
        local okp, ep = util.require_tile(p, 'bounds')
        if not okp then return nil, ep end
        return p
    end
    if args.x1 ~= nil or args.y1 ~= nil or args.z1 ~= nil then
        local p1, e = util.pos({ x = args.x1, y = args.y1, z = args.z1 })
        if not p1 then return nil, 'x1/y1/z1: ' .. e end
        local p2, e2 = util.pos({ x = args.x2, y = args.y2, z = args.z2 })
        if not p2 then return nil, 'x2/y2/z2: ' .. e2 end
        if p2.x < p1.x then p1.x, p2.x = p2.x, p1.x end
        if p2.y < p1.y then p1.y, p2.y = p2.y, p1.y end
        if p2.z < p1.z then p1.z, p2.z = p2.z, p1.z end
        local ok1, e1 = util.require_tile(p1, 'bounds start')
        if not ok1 then return nil, e1 end
        local ok2, e2r = util.require_tile(p2, 'bounds end')
        if not ok2 then return nil, e2r end
        return p1, p2
    end
    local cx, e = util.integer(args.x, 'x')
    if not cx then return nil, e end
    local cy; cy, e = util.integer(args.y, 'y'); if not cy then return nil, e end
    local cz; cz, e = util.integer(args.z, 'z'); if not cz then return nil, e end
    local okc, ecenter = util.require_tile({ x = cx, y = cy, z = cz }, 'bounds center')
    if not okc then return nil, ecenter end
    local r, e2 = util.integer(args.radius or 10, 'radius', { min = 1, max = 80 })
    if not r then return nil, e2 end
    return { x = math.max(0, cx - r), y = math.max(0, cy - r), z = cz },
           { x = cx + r, y = cy + r, z = cz }
end

M["world.tile"] = function(args, ctx)
    local okf, errf = util.require_map()
    if not okf then return nil, errf end
    local p, err = util.pos(args)
    if not p then return nil, err end
    local okp, errp = util.require_tile(p, 'tile')
    if not okp then return nil, errp end
    local info = tile_info(p)
    info.pos = { x = p.x, y = p.y, z = p.z }
    local okblk, blk = pcall(dfhack.maps.getTileBlock, p)
    if okblk and blk then
        pcall(function() info.block_designated = blk.flags.designated == true end)
    end
    local okb, b = pcall(dfhack.buildings.findAtTile, p)
    if okb and b then
        info.building = {
            id = b.id,
            type = enum_name(df.building_type, b:getType()),
            subtype = b:getSubtype(),
            custom = b:getCustomType(),
            name = (function() local ok, n = pcall(function() return b:getName() end); return ok and n or nil end)(),
        }
    end
    local okc, cz = pcall(dfhack.buildings.findCivzonesAt, p)
    if okc and cz then
        info.civzones = {}
        for _, z in ipairs(cz) do
            info.civzones[#info.civzones + 1] = { id = z.id, type = enum_name(df.civzone_type, z:getSubtype()) }
        end
    end
    return info
end

M["world.scan"] = function(args, ctx)
    local okf, errf = util.require_map()
    if not okf then return nil, errf end
    local p1, p2 = bounds_from_args(args)
    if not p1 then return nil, p2 end
    local sx, sy, sz = dfhack.maps.getTileSize()
    p1.x, p1.y, p1.z = util.clamp(p1.x, 0, sx - 1), util.clamp(p1.y, 0, sy - 1), util.clamp(p1.z, 0, sz - 1)
    p2.x, p2.y, p2.z = util.clamp(p2.x, 0, sx - 1), util.clamp(p2.y, 0, sy - 1), util.clamp(p2.z, 0, sz - 1)
    local total = (p2.x - p1.x + 1) * (p2.y - p1.y + 1) * (p2.z - p1.z + 1)
    local limit = 50000
    if total > limit then return nil, ('scan area too large (%d tiles; limit %d)'):format(total, limit) end
    local want = args.find
    local findable = {
        tree = true, sapling = true, shrub = true, wall = true, floor = true,
        ramp = true, stairs = true, fortification = true, boulder = true,
        soil = true, stone = true, mineral = true, open = true, other = true,
        liquid = true,
    }
    if want ~= nil and not findable[want] then
        return nil, 'unknown find category: ' .. tostring(want)
            .. ' (choices: tree, sapling, shrub, wall, floor, ramp, stairs, fortification, boulder, soil, stone, mineral, open, other, liquid)'
    end
    local counts, samples = {}, {}
    local sample_limit, sle = util.integer(args.sample_limit or 20, 'sample_limit', { min = 0, max = 100000 })
    if not sample_limit then return nil, sle end
    for z = p1.z, p2.z do
        for x = p1.x, p2.x do
            for y = p1.y, p2.y do
                local pos = { x = x, y = y, z = z }
                local info = tile_info(pos)
                local cat = classify(info)
                if info.flow_size and info.flow_size > 0 and info.liquid_type then cat = 'liquid' end
                counts[cat] = (counts[cat] or 0) + 1
                if not info.hidden then counts.visible = (counts.visible or 0) + 1 else counts.hidden = (counts.hidden or 0) + 1 end
                if info.dig ~= 'No' then counts.designated = (counts.designated or 0) + 1 end
                if info.smooth and info.smooth > 0 then counts.smooth = (counts.smooth or 0) + 1 end
                if want and cat == want then
                    local list = samples[cat] or {}
                    if #list < sample_limit then list[#list + 1] = { x = x, y = y, z = z, type = info.type, shape = info.shape } end
                    samples[cat] = list
                end
            end
        end
    end
    if want and not samples[want] then samples[want] = {} end
    return {
        bounds = { x1 = p1.x, y1 = p1.y, z1 = p1.z, x2 = p2.x, y2 = p2.y, z2 = p2.z },
        scanned = total,
        counts = counts,
        samples = samples,
    }
end

M["world.reachable"] = function(args, ctx)
    local okf, errf = util.require_map()
    if not okf then return nil, errf end
    local p, e = util.pos(args)
    if not p then return nil, e end
    if not dfhack.maps.isValidTilePos(p) then return nil, 'tile position outside map' end
    local reachable, info = util.reachable_from_fort(p)
    return {
        target = { x = p.x, y = p.y, z = p.z },
        reachable = reachable == true,
        access_pos = reachable and info and { x = info.x, y = info.y, z = info.z } or nil,
        reason = not reachable and tostring(info or 'unreachable') or nil,
    }
end

M["world.find_spot"] = function(args, ctx)
    local okf, errf = util.require_map()
    if not okf then return nil, errf end
    local p1, p2 = bounds_from_args(args)
    if not p1 then return nil, p2 end
    local width, we = util.integer(args.width or 1, 'width', { min = 1, max = 20 })
    if not width then return nil, we end
    local height, he = util.integer(args.height or 1, 'height', { min = 1, max = 20 })
    if not height then return nil, he end
    local sx, sy, sz = dfhack.maps.getTileSize()
    p1.x, p1.y, p1.z = util.clamp(p1.x, 0, sx - 1), util.clamp(p1.y, 0, sy - 1), util.clamp(p1.z, 0, sz - 1)
    p2.x, p2.y, p2.z = util.clamp(p2.x, 0, sx - 1), util.clamp(p2.y, 0, sy - 1), util.clamp(p2.z, 0, sz - 1)
    local check_reach, cre = util.bool_arg(args.check_reachability, 'check_reachability', true)
    if check_reach == nil then return nil, cre end
    local ref_x = math.floor((p1.x + p2.x) / 2)
    local ref_y = math.floor((p1.y + p2.y) / 2)
    if args.x ~= nil then
        local v, e = util.number(args.x, 'x')
        if not v then return nil, e end
        ref_x = v
    end
    if args.y ~= nil then
        local v, e = util.number(args.y, 'y')
        if not v then return nil, e end
        ref_y = v
    end
    local scanned, best, best_d = 0, nil, nil
    for z = p1.z, p2.z do
        for x = p1.x, p2.x - width + 1 do
            for y = p1.y, p2.y - height + 1 do
                scanned = scanned + 1
                local ok = true
                for dx = 0, width - 1 do
                    if ok then
                        for dy = 0, height - 1 do
                            local pos = { x = x + dx, y = y + dy, z = z }
                            local info = tile_info(pos)
                            local flags = dfhack.maps.getTileFlags(pos)
                            if info.shape ~= 'FLOOR' or flags.hidden or (flags.flow_size and flags.flow_size > 0) then
                                ok = false
                                break
                            end
                            local okb, b = pcall(dfhack.buildings.findAtTile, pos)
                            if okb and b then ok = false; break end
                            local okc, cz = pcall(dfhack.buildings.findCivzonesAt, pos)
                            if okc and cz and #cz > 0 then ok = false; break end
                            if check_reach and not util.reachable_from_fort(pos) then ok = false; break end
                        end
                    end
                end
                if ok then
                    local cx, cy = x + (width - 1) / 2, y + (height - 1) / 2
                    local d = (cx - ref_x) ^ 2 + (cy - ref_y) ^ 2
                    if not best or d < best_d then
                        best = { x = x, y = y, z = z }
                        best_d = d
                    end
                end
            end
        end
    end
    if best then
        return { found = true, reachable = check_reach or nil, x = best.x, y = best.y, z = best.z,
                 width = width, height = height, scanned = scanned, reachability_checked = check_reach }
    end
    return {
        found = false, width = width, height = height, scanned = scanned,
        bounds = { x1 = p1.x, y1 = p1.y, z1 = p1.z, x2 = p2.x, y2 = p2.y, z2 = p2.z },
        reachability_checked = check_reach,
    }
end

M["world.aquifer"] = function(args, ctx)
    local okf, errf = util.require_map()
    if not okf then return nil, errf end
    local action = tostring(args.action or 'list'):lower()
    if action ~= 'list' and action ~= 'drain' then
        return nil, 'action must be "list" or "drain"'
    end
    local dry = util.bool(args.dry_run, false)
    if dry == nil then return nil, 'dry_run must be boolean' end
    local all = util.bool(args.all, false)
    if all == nil then return nil, 'all must be boolean' end
    local sx, sy, sz = dfhack.maps.getTileSize()
    if all then
        if action == 'drain' and not dry then
            local ok, err = pcall(dfhack.run_command, 'aquifer', 'drain', '--all', '-q')
            if not ok then return nil, 'aquifer drain failed: ' .. tostring(err) end
        end
        return { action = action, all = true, dry_run = dry, drained = dry and 0 or nil }
    end
    local p1, p2 = bounds_from_args(args)
    if not p1 then return nil, p2 end
    p1.x, p1.y, p1.z = util.clamp(p1.x, 0, sx - 1), util.clamp(p1.y, 0, sy - 1), util.clamp(p1.z, 0, sz - 1)
    p2.x, p2.y, p2.z = util.clamp(p2.x, 0, sx - 1), util.clamp(p2.y, 0, sy - 1), util.clamp(p2.z, 0, sz - 1)
    local total = (p2.x - p1.x + 1) * (p2.y - p1.y + 1) * (p2.z - p1.z + 1)
    if total > 200000 then return nil, ('aquifer scan too large (%d; limit 200000); use smaller bounds or all=true'):format(total) end
    local function count_aquifers()
        local n, heavy = 0, 0
        for z = p1.z, p2.z do
            for x = p1.x, p2.x do
                for y = p1.y, p2.y do
                    local pos = { x = x, y = y, z = z }
                    if dfhack.maps.isTileAquifer(pos) then
                        n = n + 1
                        if dfhack.maps.isTileHeavyAquifer(pos) then heavy = heavy + 1 end
                    end
                end
            end
        end
        return n, heavy
    end
    local before, heavy_before = count_aquifers()
    if action == 'drain' and not dry and before > 0 then
        local a = ('%d,%d,%d'):format(p1.x, p1.y, p1.z)
        local b = ('%d,%d,%d'):format(p2.x, p2.y, p2.z)
        local ok, err = pcall(dfhack.run_command, 'aquifer', 'drain', a, b, '-q')
        if not ok then return nil, 'aquifer drain failed: ' .. tostring(err) end
    end
    local after, heavy_after = count_aquifers()
    return {
        action = action, dry_run = dry,
        bounds = { x1 = p1.x, y1 = p1.y, z1 = p1.z, x2 = p2.x, y2 = p2.y, z2 = p2.z },
        aquifer_tiles_before = before, heavy_before = heavy_before,
        aquifer_tiles_after = after, heavy_after = heavy_after,
        drained = before - after,
    }
end

M["world.depot_access"] = function(args, ctx)
    local okf, errf = util.require_map()
    if not okf then return nil, errf end
    local ok, plugin = pcall(require, 'plugins.pathable')
    if not ok then return nil, 'cannot load plugins.pathable: ' .. tostring(plugin) end
    local out = { depots = 0, wagons = nil, animals = nil }
    pcall(function()
        local vec = df.global.world.buildings.other.TRADE_DEPOT
        if vec then out.depots = #vec end
    end)
    local okw, wagons = pcall(plugin.getDepotAccessibleByWagons, true)
    if okw then out.wagons = wagons and true or false else out.wagons_error = tostring(wagons) end
    local oka, animals = pcall(plugin.getDepotAccessibleByAnimals)
    if oka then out.animals = animals and true or false else out.animals_error = tostring(animals) end
    return out
end

M._meta = {
    ["world.tile"] = { read = true, description = "Inspect one tile: terrain, flags, building, civzone", params = { "x", "y", "z" } },
    ["world.scan"] = { read = true, description = "Scan a map region for terrain/feature counts and sample positions", params = { "x1,y1,z1,x2,y2,z2 OR x,y,z,radius", "find" } },
    ["world.reachable"] = { read = true, description = "Check whether citizens can path to a tile (or adjacent tile)", params = { "x", "y", "z" } },
    ["world.find_spot"] = { read = true, description = "Find a clear reachable floor rectangle (no buildings/civzones/liquid) in bounds", params = { "x1,y1,z1,x2,y2,z2 OR x,y,z,radius", "width=1", "height=1", "check_reachability=true" } },
    ["world.aquifer"] = { read = false, description = "List or drain aquifer tiles in a bounded region (or all=true map-wide) with DFHack aquifer command; supports dry_run", params = { "action=list|drain", "x1,y1,z1,x2,y2,z2 OR x,y,z,radius", "all=false", "dry_run=false" } },
    ["world.depot_access"] = { read = true, description = "Query DFHack pathable plugin for Trade Depot accessibility by wagons (3-wide route from map edge) and pack animals", params = {} },
}

return M
