-- Can anything walk in, and what a lever pull would do. Both flood the walkable
-- map with chosen bridges treated as raised, over tiles the player has seen.
local util = require('dfctl.util')

local M = {}

local LIMIT = 250000   -- tiles; a whole embark's open surface is well under this

local function key(x, y, z) return z * 1048576 + y * 1024 + x end

local function built(b) return b:getBuildStage() >= b:getMaxBuildStage() end

-- The bridges a lever works.
local function bridges_of(lever)
    local out = {}
    for _, m in ipairs(lever.linked_mechanisms) do
        local ref = dfhack.items.getGeneralRef(m, df.general_ref_type.BUILDING_HOLDER)
        local b = ref and ref:getBuilding()
        if b and b:getType() == df.building_type.Bridge then out[#out + 1] = b end
    end
    return out
end

local function levers()
    local out = {}
    for _, b in ipairs(df.global.world.buildings.other.TRAP) do
        if b.trap_type == df.trap_type.Lever and built(b) then out[#out + 1] = b end
    end
    return out
end

-- Tiles that stop being walkable once these bridges are up: the edge a drawbridge
-- stands on becomes a wall, and the rest is whatever lies underneath.
local function raised_tiles(bridges)
    local shut = {}
    for _, b in ipairs(bridges) do
        local d = df.building_bridgest.T_direction[b.direction]
        for x = b.x1, b.x2 do
            for y = b.y1, b.y2 do
                local wall = (d == 'Up' and y == b.y1) or (d == 'Down' and y == b.y2)
                    or (d == 'Left' and x == b.x1) or (d == 'Right' and x == b.x2)
                local tt = dfhack.maps.getTileType(x, y, b.z)
                local shape = tt and df.tiletype.attrs[tt].shape
                if wall or not (shape and df.tiletype_shape.attrs[shape].walkable) then
                    shut[key(x, y, b.z)] = true
                end
            end
        end
    end
    return shut
end

local function shape_at(x, y, z)
    local tt = dfhack.maps.getTileType(x, y, z)
    return tt and df.tiletype.attrs[tt].shape
end

-- A ramp leads up only with open space over it and a wall beside it to climb.
local function ramp_climbs(low)
    if shape_at(low.x, low.y, low.z) ~= df.tiletype_shape.RAMP then return false end
    if shape_at(low.x, low.y, low.z + 1) ~= df.tiletype_shape.RAMP_TOP then return false end
    for dx = -1, 1 do
        for dy = -1, 1 do
            if shape_at(low.x + dx, low.y + dy, low.z) == df.tiletype_shape.WALL then return true end
        end
    end
    return false
end

-- Whether a walker can go between two neighbouring tiles (Maps::canStepBetween,
-- which this DFHack does not offer to Lua).
local function can_step(a, b)
    local group = dfhack.maps.getWalkableGroup(b)
    -- the game's own connectivity bounds the guess below
    if group == 0 or group ~= dfhack.maps.getWalkableGroup(a) then return false end
    if a.z == b.z then return true end
    local low, high = a, b
    if a.z > b.z then low, high = b, a end
    if low.x == high.x and low.y == high.y then
        local up, down = shape_at(low.x, low.y, low.z), shape_at(high.x, high.y, high.z)
        local S = df.tiletype_shape
        return (up == S.STAIR_UP or up == S.STAIR_UPDOWN) and (down == S.STAIR_DOWN or down == S.STAIR_UPDOWN)
    end
    return ramp_climbs(low)
end

-- Breadth first from a tile. visit(x, y, z, steps, node) returning true stops it.
local function flood(start, shut, visit)
    local root = { x = start.x, y = start.y, z = start.z, steps = 0 }
    local queue, seen, head = { root }, { [key(start.x, start.y, start.z)] = true }, 1
    local from = xyz2pos(0, 0, 0)
    local to = xyz2pos(0, 0, 0)
    while queue[head] and head <= LIMIT do
        local n = queue[head]
        head = head + 1
        if visit(n.x, n.y, n.z, n.steps, n) then return true end
        from.x, from.y, from.z = n.x, n.y, n.z
        for dz = -1, 1 do
            for dx = -1, 1 do
                for dy = -1, 1 do
                    local x, y, z = n.x + dx, n.y + dy, n.z + dz
                    local k = key(x, y, z)
                    if not seen[k] and not shut[k] and x >= 0 and y >= 0 and z >= 0 then
                        to.x, to.y, to.z = x, y, z
                        if dfhack.maps.isTileVisible(x, y, z) and can_step(from, to) then
                            seen[k] = true
                            queue[#queue + 1] = { x = x, y = y, z = z, steps = n.steps + 1, prev = n }
                        end
                    end
                end
            end
        end
    end
    return false
end

-- A path as the points where it turns, from the map edge inward.
local function corners(node)
    local path = {}
    while node do path[#path + 1] = node; node = node.prev end
    local out = {}
    for i, p in ipairs(path) do
        local a, b = path[i - 1], path[i + 1]
        if not a or not b or p.x - a.x ~= b.x - p.x or p.y - a.y ~= b.y - p.y or p.z - a.z ~= b.z - p.z then
            out[#out + 1] = ('%d,%d,%d'):format(p.x, p.y, p.z)
        end
    end
    return out
end

local function lever_tile(b) return { x = b.centerx, y = b.centery, z = b.z } end

M["fort.secure"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local pos, e = util.pos(args); if not pos then return nil, e end
    if not (dfhack.maps.isTileVisible(pos.x, pos.y, pos.z)
            and dfhack.maps.getWalkableGroup(xyz2pos(pos.x, pos.y, pos.z)) > 0) then
        return nil, 'x,y,z must be a seen tile a dwarf can stand on, inside the fort (e.g. beside the stairs)'
    end
    local raised, ids = {}, {}
    if args.raised ~= nil then
        local list = args.raised
        if type(list) ~= 'table' then list = { list } end
        for _, v in ipairs(list) do
            local b = df.building.find(tonumber(v) or -1)
            if not b or b:getType() ~= df.building_type.Bridge or not built(b) then
                return nil, 'raised: ' .. tostring(v) .. ' is not a built bridge'
            end
            raised[#raised + 1], ids[#ids + 1] = b, b.id
        end
    else
        local had = {}
        for _, l in ipairs(levers()) do
            for _, b in ipairs(bridges_of(l)) do
                if not had[b.id] and built(b) then
                    had[b.id] = true
                    raised[#raised + 1], ids[#ids + 1] = b, b.id
                end
            end
        end
    end
    local wanted, left = {}, 0
    for _, l in ipairs(levers()) do
        local works = {}
        for _, b in ipairs(bridges_of(l)) do
            for _, id in ipairs(ids) do
                if b.id == id then works[#works + 1] = id end
            end
        end
        if #works > 0 then
            local p = lever_tile(l)
            local row = { id = l.id, name = l.name ~= '' and util.utf8(l.name) or nil, bridges = works, inside = false }
            wanted[key(p.x, p.y, p.z)], left = row, left + 1
        end
    end
    local rows = {}
    for _, row in pairs(wanted) do rows[#rows + 1] = row end
    table.sort(rows, function(a, b) return a.id < b.id end)
    local size_x, size_y = dfhack.maps.getTileSize()
    local breach
    flood(pos, raised_tiles(raised), function(x, y, z, steps, node)
        local row = wanted[key(x, y, z)]
        if row and not row.inside then row.inside, row.steps, left = true, steps, left - 1 end
        if not breach and (x == 0 or y == 0 or x == size_x - 1 or y == size_y - 1) then breach = node end
        return breach ~= nil and left == 0
    end)
    return {
        secure = breach == nil, raised = ids, way_in = breach and corners(breach) or nil, levers = rows,
        note = 'walking only, over seen tiles: flyers, climbers, swimmers and door breakers are not considered',
    }
end

-- What pulling this lever to raise its bridges would do to the fort's own dwarves.
-- Returns nil when it raises nothing.
function M._pull(lever)
    local raising = {}
    for _, b in ipairs(bridges_of(lever)) do
        if not b.gate_flags.raised then raising[#raising + 1] = b end
    end
    local start = lever_tile(lever)
    local group = dfhack.maps.getWalkableGroup(xyz2pos(start.x, start.y, start.z))
    local on_bridge, outside, at = {}, {}, {}
    for _, u in ipairs(dfhack.units.getCitizens()) do
        local x, y, z = dfhack.units.getPosition(u)
        local near = false
        for _, b in ipairs(raising) do
            near = near or (z == b.z and x >= b.x1 - 1 and x <= b.x2 + 1 and y >= b.y1 - 1 and y <= b.y2 + 1)
        end
        if near then on_bridge[#on_bridge + 1] = util.unit_name(u) end
        if group > 0 and dfhack.maps.getWalkableGroup(xyz2pos(x, y, z)) == group then
            local k = key(x, y, z)
            at[k] = at[k] or {}
            table.insert(at[k], u)
            outside[u.id] = util.unit_name(u)
        end
    end
    local nearest
    flood(start, raised_tiles(raising), function(x, y, z, steps)
        for _, u in ipairs(at[key(x, y, z)] or {}) do
            outside[u.id] = nil
            nearest = nearest or { id = u.id, name = util.unit_name(u), steps = steps }
        end
        return next(outside) == nil
    end)
    local shut_out = {}
    for _, name in pairs(outside) do shut_out[#shut_out + 1] = name end
    table.sort(shut_out)
    return { raises = #raising > 0, on_or_beside = on_bridge, shut_out = shut_out, nearest = nearest }
end

M._meta = {
    ["fort.secure"] = { read = true, description = "With bridges raised, can anything walk from the map edge to x,y,z (a tile inside the fort)? Shows the way in, and whether each lever is inside and how far. raised= bridge ids (default: every lever-linked bridge)", params = { "x", "y", "z", "raised=[ids]" } },
}

return M
