-- Looking at the map (only what has been discovered) and draining aquifers.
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
    -- the player sees nothing of an undiscovered tile but what they marked on it
    if flags.hidden then
        return { hidden = true, dig = enum_name(df.tile_dig_designation, flags.dig),
            smooth = flags.smooth, dig_priority = dig_priority }
    end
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
    if info.hidden then return 'unrevealed' end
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

-- Looking at an area takes the camera there, so whoever is watching sees what
-- the agent sees. auto_reveal=false leaves it where it is.
local function look_at(args, p1, p2)
    util.auto_reveal(args, {
        x = math.floor((p1.x + p2.x) / 2),
        y = math.floor((p1.y + p2.y) / 2),
        z = p1.z,
    })
end

-- One short row per tile of a rectangle, so nobody loops over world.tile.
local function tile_rows(args)
    local p1, p2 = bounds_from_args(args)
    if not p1 then return nil, p2 end
    local sx, sy, sz = dfhack.maps.getTileSize()
    p2.x, p2.y, p2.z = util.clamp(p2.x, 0, sx - 1), util.clamp(p2.y, 0, sy - 1), util.clamp(p2.z, 0, sz - 1)
    local n = (p2.x - p1.x + 1) * (p2.y - p1.y + 1) * (p2.z - p1.z + 1)
    if n > 400 then return nil, ('area too large (%d tiles; limit 400). world.map draws bigger areas'):format(n) end
    look_at(args, p1, p2)
    local out = {}
    for z = p1.z, p2.z do
        for y = p1.y, p2.y do
            for x = p1.x, p2.x do
                local pos = { x = x, y = y, z = z }
                if util.require_tile(pos, 'tile') then
                    local info = tile_info(pos)
                    local row = { x = x, y = y, z = z, hidden = info.hidden and true or false,
                        shape = info.shape, material = info.material, dig = info.dig ~= 'No' and info.dig or nil }
                    if not info.hidden then
                        if info.flow_size > 0 then
                            row.liquid = util.is_magma(info.liquid_type) and 'magma' or 'water'
                            row.depth = info.flow_size
                        end
                        local b = dfhack.buildings.findAtTile(pos)
                        if b then row.building, row.building_id = enum_name(df.building_type, b:getType()), b.id end
                    end
                    out[#out + 1] = row
                end
            end
        end
    end
    return { count = #out, tiles = out }
end

M["world.tile"] = function(args, ctx)
    local okf, errf = util.require_map()
    if not okf then return nil, errf end
    if args.x2 ~= nil or args.x1 ~= nil then return tile_rows(args) end
    local p, err = util.pos(args)
    if not p then return nil, err end
    local okp, errp = util.require_tile(p, 'tile')
    if not okp then return nil, errp end
    look_at(args, p, p)
    local info = tile_info(p)
    info.pos = { x = p.x, y = p.y, z = p.z }
    if not info.hidden then
        local site = util.farm_site(p.x, p.y, p.z)
        if next(site) then info.farm_crops = util.farm_crops_at(site) end
    end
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

local BUILDING_CHARS = {
    Bed = 'B', Door = 'D', Table = 'A', Chair = 'C', Cabinet = 'N', Box = 'O', Coffin = 'K',
    Workshop = 'W', Furnace = 'F', Stockpile = '=', FarmPlot = 'P', Trap = 'L', Bridge = 'G',
    Hatch = 'H', TradeDepot = 'M', TractionBench = 'R', Construction = 'c', ScrewPump = 'S', Well = 'U',
}
local MAP_LEGEND = {
    ['?'] = 'unrevealed', ['#'] = 'wall', ['.'] = 'floor', [' '] = 'open air', ['^'] = 'ramp',
    ['v'] = 'ramp top', ['<'] = 'up stair', ['>'] = 'down stair', ['X'] = 'up/down stair',
    ['T'] = 'tree', ['"'] = 'shrub or sapling', ['~'] = 'shallow water (<3)', ['≈'] = 'deep water (3+)', ['!'] = 'magma',
    ['d'] = 'marked for digging', ['@'] = 'citizen', ['*'] = 'other building',
}
for name, ch in pairs(BUILDING_CHARS) do MAP_LEGEND[ch] = name end

local SHAPE_CHARS = {
    wall = '#', floor = '.', boulder = '.', open = ' ', tree = 'T', shrub = '"', sapling = '"',
    fortification = '#',
}

local function map_char(pos, citizens, depth)
    local info = tile_info(pos)
    if info.dig ~= 'No' then return 'd' end  -- the player's own mark, shown even if unrevealed
    if info.hidden then return '?' end
    if citizens[pos.x .. ',' .. pos.y] then return '@' end
    local okb, b = pcall(dfhack.buildings.findAtTile, pos)
    if okb and b then
        return BUILDING_CHARS[enum_name(df.building_type, b:getType())] or '*'
    end
    if info.flow_size and info.flow_size > 0 then
        if util.is_magma(info.liquid_type) then return '!' end
        if depth then return tostring(info.flow_size) end
        return info.flow_size >= 3 and '≈' or '~'
    end
    local shape = info.shape
    if shape == 'RAMP' then return '^' end
    if shape == 'RAMP_TOP' then return 'v' end
    if shape == 'STAIR_UP' then return '<' end
    if shape == 'STAIR_DOWN' then return '>' end
    if shape == 'STAIR_UPDOWN' then return 'X' end
    return SHAPE_CHARS[classify(info)] or (shape == 'EMPTY' and ' ') or '#'
end

M["world.map"] = function(args, ctx)
    local okf, errf = util.require_map()
    if not okf then return nil, errf end
    local p1, p2 = bounds_from_args(args)
    if not p1 then return nil, p2 end
    p2 = p2 or p1
    if p1.z ~= p2.z then return nil, 'world.map draws one z-level at a time' end
    local sx, sy = dfhack.maps.getTileSize()
    p2.x, p2.y = util.clamp(p2.x, 0, sx - 1), util.clamp(p2.y, 0, sy - 1)
    local width, height = p2.x - p1.x + 1, p2.y - p1.y + 1
    if width > 100 or height > 100 then
        return nil, ('map area too large (%dx%d; limit 100x100)'):format(width, height)
    end
    look_at(args, p1, p2)
    local depth, de = util.bool_arg(args.depth, 'depth', false)
    if depth == nil then return nil, de end
    local citizens = {}
    for _, u in ipairs(dfhack.units.getCitizens()) do
        if u.pos.z == p1.z then citizens[u.pos.x .. ',' .. u.pos.y] = true end
    end
    local hundreds, tens, ones = {}, {}, {}
    for x = p1.x, p2.x do
        hundreds[#hundreds + 1] = tostring(math.floor(x / 100) % 10)
        tens[#tens + 1] = tostring(math.floor(x / 10) % 10)
        ones[#ones + 1] = tostring(x % 10)
    end
    local rows = {
        { y = 'x/100', row = table.concat(hundreds) },   -- read each column downward
        { y = 'x/10', row = table.concat(tens) },
        { y = 'x%10', row = table.concat(ones) },
    }
    local used = {}
    for y = p1.y, p2.y do
        local line = {}
        for x = p1.x, p2.x do
            local ch = map_char({ x = x, y = y, z = p1.z }, citizens, depth)
            used[ch] = MAP_LEGEND[ch] or ('water, ' .. ch .. '/7 deep')
            line[#line + 1] = ch
        end
        rows[#rows + 1] = { y = y, row = table.concat(line) }
    end
    return { x1 = p1.x, x2 = p2.x, z = p1.z, rows = rows, legend = used }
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
        liquid = true, unrevealed = true, sand = true,
    }
    if want ~= nil and not findable[want] then
        return nil, 'unknown find category: ' .. tostring(want)
            .. ' (choices: tree, sapling, shrub, wall, floor, ramp, stairs, fortification, boulder, soil, stone, mineral, open, other, liquid, unrevealed, sand)'
    end
    look_at(args, p1, p2)
    local counts, samples = {}, {}
    local sample_limit, sle = util.integer(args.sample_limit or 20, 'sample_limit', { min = 0, max = 100000 })
    if not sample_limit then return nil, sle end
    for z = p1.z, p2.z do
        for x = p1.x, p2.x do
            for y = p1.y, p2.y do
                local pos = { x = x, y = y, z = z }
                local info = tile_info(pos)
                local cat = classify(info)
                if info.flow_size and info.flow_size > 0 then cat = 'liquid' end
                counts[cat] = (counts[cat] or 0) + 1
                if not info.hidden then counts.visible = (counts.visible or 0) + 1 else counts.hidden = (counts.hidden or 0) + 1 end
                if info.dig ~= 'No' then counts.designated = (counts.designated or 0) + 1 end
                if info.smooth and info.smooth > 0 then counts.smooth = (counts.smooth or 0) + 1 end
                -- soil, stone and mineral are what a tile is made of, whatever its shape
                local made_of = nil
                if not info.hidden then
                    local material = tostring(info.material or '')
                    if material == 'SOIL' or material:find('^GRASS') then made_of = 'soil'
                    elseif material == 'STONE' then made_of = 'stone'
                    elseif material == 'MINERAL' then made_of = 'mineral' end
                end
                if made_of and made_of ~= cat then counts[made_of] = (counts[made_of] or 0) + 1 end
                local sand = not info.hidden and util.tile_is_sand(x, y, z)
                if sand then counts.sand = (counts.sand or 0) + 1 end
                if want and (cat == want or made_of == want or (want == 'sand' and sand)) then
                    local list = samples[want] or {}
                    if #list < sample_limit then list[#list + 1] = { x = x, y = y, z = z, type = info.type, shape = info.shape } end
                    samples[want] = list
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
    -- which citizens can walk to the tile or next to it
    local can, cannot = 0, {}
    for _, u in ipairs(dfhack.units.getCitizens()) do
        local ok = false
        for dx = -1, 1 do
            for dy = -1, 1 do
                local t = xyz2pos(p.x + dx, p.y + dy, p.z)
                ok = ok or (dfhack.maps.isValidTilePos(t) and dfhack.maps.canWalkBetween(u.pos, t))
            end
        end
        if ok then can = can + 1
        elseif #cannot < 20 then cannot[#cannot + 1] = { unit_id = u.id, name = util.unit_name(u) } end
    end
    return {
        citizens_who_can = can, citizens_who_cannot = cannot,
        target = { x = p.x, y = p.y, z = p.z },
        reachable = reachable == true,
        access_pos = reachable and info and { x = info.x, y = info.y, z = info.z } or nil,
        reason = not reachable and tostring(info or 'unreachable') or nil,
    }
end

-- Find a width x height patch of clear floor within bounds, nearest a point. Every
-- placement is tried; `rejected` counts why the others failed, so that "nothing
-- found" says what to fix (dig, clear, or widen the search).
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
    -- Furniture usually goes inside a room's zone, so a single tile may be zoned;
    -- larger areas (workshops, plots) stay outside zones unless asked.
    local allow_zones, aze = util.bool_arg(args.allow_zones, 'allow_zones', width == 1 and height == 1)
    if allow_zones == nil then return nil, aze end
    local plant
    if args.crop ~= nil then
        local idx, p = util.find_plant(args.crop)
        if not idx then return nil, p end
        plant = p
    end
    local function blocker(pos)
        local info = tile_info(pos)
        local flags = dfhack.maps.getTileFlags(pos)
        if flags.hidden then return 'unrevealed' end
        if info.shape ~= 'FLOOR' then return 'not_floor' end
        if flags.flow_size and flags.flow_size > 0 then return 'liquid' end
        local okb, b = pcall(dfhack.buildings.findAtTile, pos)
        if okb and b then return 'building_or_stockpile' end
        if not allow_zones then
            local okc, cz = pcall(dfhack.buildings.findCivzonesAt, pos)
            if okc and cz and #cz > 0 then return 'zone' end
        end
        if plant and not util.crop_grows(plant, util.farm_site(pos.x, pos.y, pos.z)) then
            return 'crop_cannot_grow'
        end
        if check_reach and not util.reachable_from_fort(pos) then return 'unreachable' end
    end
    local scanned, best, best_d, rejected = 0, nil, nil, {}
    for z = p1.z, p2.z do
        for x = p1.x, p2.x - width + 1 do
            for y = p1.y, p2.y - height + 1 do
                scanned = scanned + 1
                local why = nil
                for dx = 0, width - 1 do
                    for dy = 0, height - 1 do
                        why = why or blocker({ x = x + dx, y = y + dy, z = z })
                    end
                end
                if why then
                    rejected[why] = (rejected[why] or 0) + 1
                else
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
        look_at(args, best, { x = best.x + width - 1, y = best.y + height - 1 })
    else
        look_at(args, p1, p2)
    end
    if best then
        return { found = true, reachable = check_reach or nil, x = best.x, y = best.y, z = best.z,
                 width = width, height = height, scanned = scanned, reachability_checked = check_reach }
    end
    return {
        found = false, width = width, height = height, scanned = scanned, rejected = rejected,
        bounds = { x1 = p1.x, y1 = p1.y, z1 = p1.z, x2 = p2.x, y2 = p2.y, z2 = p2.z },
        reachability_checked = check_reach,
    }
end

-- List or drain water-bearing tiles. Draining uses DFHack's aquifer tool: a
-- deliberate shortcut past a hazard, and no player action does it. Counts are
-- taken before and after so the reply shows what actually changed.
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
        -- count per level, looking only in blocks the game marks as holding aquifer
        local function count_all()
            local by_z, total = {}, 0
            for _, block in ipairs(df.global.world.map.map_blocks) do
                if block.flags.has_aquifer then
                    local p = block.map_pos
                    for dx = 0, 15 do
                        for dy = 0, 15 do
                            if dfhack.maps.isTileAquifer({ x = p.x + dx, y = p.y + dy, z = p.z }) then
                                by_z[p.z] = (by_z[p.z] or 0) + 1
                                total = total + 1
                            end
                        end
                    end
                end
            end
            local levels = {}
            for z, n in pairs(by_z) do levels[#levels + 1] = { z = z, tiles = n } end
            table.sort(levels, function(a, b) return a.z > b.z end)
            return total, levels
        end
        local before, levels = count_all()
        if action == 'drain' and not dry and before > 0 then
            local ok, err = pcall(dfhack.run_command, 'aquifer', 'drain', '--all', '-q')
            if not ok then return nil, 'aquifer drain failed: ' .. tostring(err) end
        end
        local after = count_all()
        return { action = action, all = true, dry_run = dry, levels = levels,
            aquifer_tiles_before = before, aquifer_tiles_after = after, drained = before - after }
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
    ["world.tile"] = { read = true, description = "Inspect one tile: terrain, flags, building, civzone, and on farmable floor the crops that grow there; x1..z2 lists a short row per tile (max 400; takes where/fields/count_by)", params = { "x", "y", "z", "x1,y1,z1,x2,y2,z2", "auto_reveal" } },
    ["world.map"] = { read = true, description = "Draw one z-level rectangle as text with a legend (max 100x100); unrevealed tiles show as ?; depth=true draws water as its depth 1-7", params = { "x1,y1,z1,x2,y2,z2 OR x,y,z,radius", "depth", "auto_reveal" } },
    ["world.scan"] = { read = true, description = "Scan a map region for terrain/feature counts and sample positions", params = { "x1,y1,z1,x2,y2,z2 OR x,y,z,radius", "find", "auto_reveal", "sample_limit" } },
    ["world.reachable"] = { read = true, description = "Check whether citizens can path to a tile (or adjacent tile), and which of them cannot", params = { "x", "y", "z" } },
    ["world.find_spot"] = { read = true, description = "Find a clear reachable floor rectangle (no buildings/stockpiles/liquid) in bounds, with crop= only where it can be farmed; 1x1 may be inside a zone, larger areas not unless allow_zones=true; when none, rejected counts why", params = { "x1,y1,z1,x2,y2,z2 OR x,y,z,radius", "width=1", "height=1", "crop", "check_reachability=true", "allow_zones", "auto_reveal" } },
    ["world.aquifer"] = { read = false, description = "List or drain aquifer tiles in a bounded region (or all=true map-wide) with DFHack aquifer command; supports dry_run", params = { "action=list|drain", "x1,y1,z1,x2,y2,z2 OR x,y,z,radius", "all=false", "dry_run=false" } },
    ["world.depot_access"] = { read = true, description = "Query DFHack pathable plugin for Trade Depot accessibility by wagons (3-wide route from map edge) and pack animals", params = {} },
}

return M
