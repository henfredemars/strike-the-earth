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

-- Would a solid object on this tile cut its neighbours off from each other?
-- Returns a tile that would be lost, or nil. Statues not yet built count too.
function M._cuts(pos)
    local shut = { [key(pos.x, pos.y, pos.z)] = true }
    for _, b in ipairs(df.global.world.buildings.other.STATUE) do
        shut[key(b.centerx, b.centery, b.z)] = true
    end
    local near = {}
    local here = { x = pos.x, y = pos.y, z = pos.z }
    for dx = -1, 1 do
        for dy = -1, 1 do
            local n = { x = pos.x + dx, y = pos.y + dy, z = pos.z }
            if (dx ~= 0 or dy ~= 0) and not shut[key(n.x, n.y, n.z)] and dfhack.maps.isTileVisible(n.x, n.y, n.z)
                    and can_step(xyz2pos(here.x, here.y, here.z), xyz2pos(n.x, n.y, n.z)) then
                near[#near + 1] = n
            end
        end
    end
    if #near < 2 then return nil end
    local left, count = {}, 0
    for i = 2, #near do left[key(near[i].x, near[i].y, near[i].z)], count = near[i], count + 1 end
    flood(near[1], shut, function(x, y, z)
        local k = key(x, y, z)
        if left[k] then left[k], count = nil, count - 1 end
        return count == 0
    end)
    local _, lost = next(left)
    return lost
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

M["fort.design_secure"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local pos, e = util.pos(args); if not pos then return nil, e end
    if not (dfhack.maps.isTileVisible(pos.x, pos.y, pos.z)
            and dfhack.maps.getWalkableGroup(xyz2pos(pos.x, pos.y, pos.z)) > 0) then
        return nil, 'x,y,z must be a seen tile a dwarf can stand on, inside the fort (e.g. beside the stairs)'
    end
    local raised, ids = {}, {}
    if args.assume_raised ~= nil then
        local list = args.assume_raised
        if type(list) ~= 'table' then list = { list } end
        for _, v in ipairs(list) do
            local b = df.building.find(tonumber(v) or -1)
            if not b or b:getType() ~= df.building_type.Bridge or not built(b) then
                return nil, 'assume_raised: ' .. tostring(v) .. ' is not a built bridge'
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
    local now = {}
    for _, b in ipairs(raised) do
        now[#now + 1] = { id = b.id, raised_now = b.gate_flags.raised }
    end
    return {
        secure_if_raised = breach == nil, assumed_raised = ids, bridges_now = now, way_in = breach and corners(breach) or nil, levers = rows,
        note = 'judges the design, not the present: see bridges_now. Walking only, over seen tiles: flyers, climbers, swimmers and door breakers are not considered',
    }
end

-- A wild animal that turned on the fort is a danger to whoever is near it, not a siege.
local function wild(u)
    return dfhack.units.isWildlife(u) and not dfhack.units.isInvader(u) and not dfhack.units.isGreatDanger(u)
end

local function dangers(animals)
    local out = {}
    for _, u in ipairs(df.global.world.units.active) do
        if dfhack.units.isAlive(u) and dfhack.units.isDanger(u) and not u.flags1.caged
            and not u.flags1.hidden_in_ambush and dfhack.units.isVisible(u) and wild(u) == animals then
            out[#out + 1] = u
        end
    end
    return out
end

-- Visible attackers: invaders and monsters.
function M._hostiles() return dangers(false) end

-- Dangerous wild animals, by kind, with how close the nearest is to a citizen.
function M._wildlife()
    local kinds, out = {}, {}
    local citizens = dfhack.units.getCitizens()
    for _, u in ipairs(dangers(true)) do
        local name = util.utf8(dfhack.units.getReadableName(u))
        local row = kinds[name]
        if not row then
            row = { name = name, count = 0, flies = df.creature_raw.find(u.race).caste[u.caste].flags.FLIER or nil }
            kinds[name], out[#out + 1] = row, row
        end
        row.count = row.count + 1
        local x, y, z = dfhack.units.getPosition(u)
        for _, c in ipairs(citizens) do
            local cx, cy, cz = dfhack.units.getPosition(c)
            local d = math.max(math.abs(x - cx), math.abs(y - cy), math.abs(z - cz))
            if not row.tiles or d < row.tiles then row.tiles, row.x, row.y, row.z = d, x, y, z end
        end
    end
    return out
end

local function group_of(x, y, z) return dfhack.maps.getWalkableGroup(xyz2pos(x, y, z)) end

-- Can a visible enemy walk to this tile as the map stands?
function M._enemy_reaches(pos)
    local group = group_of(pos.x, pos.y, pos.z)
    if group == 0 then return false end
    for _, u in ipairs(M._hostiles()) do
        if group_of(dfhack.units.getPosition(u)) == group then return true end
    end
    return false
end

-- Why sending these units to a tile risks drowning them, or nil. Looks at the
-- shortest walking way from each; the game counts water this deep as walkable.
local DEEP, SWIMS = 4, 2

function M._water_way(units, pos)
    local at, left = {}, 0
    for _, u in ipairs(units) do
        local x, y, z = dfhack.units.getPosition(u)
        local k = key(x, y, z)
        at[k] = at[k] or {}
        table.insert(at[k], u)
        left = left + 1
    end
    local wet, deepest, where = {}, 0, nil
    flood(pos, {}, function(x, y, z, steps, node)
        for _, u in ipairs(at[key(x, y, z)] or {}) do
            left = left - 1
            local p = node.prev   -- the tile the unit stands on doesn't count
            while p do
                local d = dfhack.maps.getTileFlags(p.x, p.y, p.z)
                if not d.liquid_type and d.flow_size >= DEEP then   -- false is water, true magma
                    if d.flow_size > deepest then deepest, where = d.flow_size, ('%d,%d,%d'):format(p.x, p.y, p.z) end
                    if dfhack.units.getEffectiveSkill(u, df.job_skill.SWIMMING) < SWIMS then wet[u.id] = util.unit_name(u) end
                end
                p = p.prev
            end
        end
        at[key(x, y, z)] = nil
        return left == 0
    end)
    local names, stuck = {}, {}
    for _, name in pairs(wet) do names[#names + 1] = name end
    for _, list in pairs(at) do
        for _, u in ipairs(list) do stuck[#stuck + 1] = util.unit_name(u) end
    end
    table.sort(names)
    table.sort(stuck)
    local why = {}
    if #names > 0 then
        why[#why + 1] = ('DROWNING RISK: the way there goes through water %d/7 deep at %s, and these cannot swim well: %s')
            :format(deepest, where, table.concat(names, ', '))
    end
    if #stuck > 0 then why[#why + 1] = 'no walking way there (water, or cut off) for: ' .. table.concat(stuck, ', ') end
    if #why > 0 then return table.concat(why, '; ') .. '. Choose a post on your side, or bridge the water' end
end

local function queued_pulls(lever)
    local n = 0
    for _, j in ipairs(lever.jobs) do
        if j.job_type == df.job_type.PullLever then n = n + 1 end
    end
    return n
end

-- Each bridge a lever works: up now, and up once moving and queued pulls are done.
function M._bridge_states(lever)
    local out = {}
    for _, b in ipairs(bridges_of(lever)) do
        local f, pulls = b.gate_flags, 0
        for _, l in ipairs(levers()) do
            for _, other in ipairs(bridges_of(l)) do
                if other.id == b.id then pulls = pulls + queued_pulls(l) end
            end
        end
        local up = (f.raised or f.raising) and not f.lowering
        if pulls % 2 == 1 then up = not up end
        out[#out + 1] = { id = b.id, raised_now = f.raised, will_be_raised = up }
    end
    return out
end

-- The burrows of the civilian alert, and whether a tile is in one of them.
local function alert_burrows()
    local out = {}
    local list = df.global.plotinfo.alerts.list
    local st = #list > 1 and list[1]   -- the civilian one only exists once set up
    if st then
        for i = 0, #st.burrows - 1 do out[#out + 1] = df.burrow.find(st.burrows[i]) end
    end
    return out
end

local function in_alert_burrow(pos)
    for _, b in ipairs(alert_burrows()) do
        if dfhack.burrows.isAssignedTile(b, xyz2pos(pos.x, pos.y, pos.z)) then return true end
    end
    return false
end

local function bridge_levers()
    local out = {}
    for _, l in ipairs(levers()) do
        if #bridges_of(l) > 0 then out[#out + 1] = l end
    end
    table.sort(out, function(a, b) return a.id < b.id end)
    return out
end

local function lever_name(l) return l.name ~= '' and util.utf8(l.name) or nil end

local function squad_rows(ctx)
    local r = require('dfctl.ops.military')['military.squads']({}, ctx)
    local out = {}
    for _, s in ipairs(r and r.squads or {}) do
        out[#out + 1] = { id = s.id, members = #s.members, order = s.order and s.order.type or nil }
    end
    return out
end

-- What the player needs to see while enemies are on the map.
function M._siege(ctx)
    local enemies = M._hostiles()
    if #enemies == 0 then return nil end
    local bridges, groups = {}, {}
    for _, l in ipairs(bridge_levers()) do
        local p = lever_tile(l)
        local g = group_of(p.x, p.y, p.z)
        if g > 0 then groups[g] = true end
        bridges[#bridges + 1] = { lever = l.id, name = lever_name(l), bridges = M._bridge_states(l) }
    end
    local rows, inside, fliers = {}, 0, 0
    for _, u in ipairs(enemies) do
        local x, y, z = dfhack.units.getPosition(u)
        local reaches = groups[group_of(x, y, z)] or false
        local flies = df.creature_raw.find(u.race).caste[u.caste].flags.FLIER
        if reaches then inside = inside + 1 end
        if flies then fliers = fliers + 1 end
        rows[#rows + 1] = { id = u.id, name = util.utf8(dfhack.units.getReadableName(u)), x = x, y = y, z = z,
            reaches_lever = reaches, flies = flies or nil }
    end
    table.sort(rows, function(a, b)
        if a.reaches_lever ~= b.reaches_lever then return a.reaches_lever end
        return a.id > b.id
    end)
    while #rows > 8 do rows[#rows] = nil end
    local civ = reqscript('gui/civ-alert')
    return { total = #enemies, reach_lever = inside, fliers = fliers, nearest_rows = rows, bridges = bridges,
        alert = { active = civ.can_clear_alarm() and true or false, burrows = #alert_burrows() },
        squads = squad_rows(ctx) }
end

M["fort.lockdown"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local force, risk, oe = M._override(args)
    if force == nil then return nil, oe end
    local post
    if args.x ~= nil or args.y ~= nil or args.z ~= nil then
        local e
        post, e = util.pos(args); if not post then return nil, e end
    end
    local out = { bridges = {}, squads = {}, waiting = {}, problems = {} }
    local function problem(text)
        out.problems[#out.problems + 1] = text
        ctx.warn(text)
    end
    local alert, ae = require('dfctl.ops.zone')['burrow.civalert']({ active = true }, ctx)
    out.alert = alert ~= nil and alert.active
    if not alert then problem('civilian alert not sounded: ' .. ae) end
    local pull = require('dfctl.ops.build')['build.pull_lever']
    local found = bridge_levers()
    if #found == 0 then problem('no lever is linked to a bridge: nothing can be raised') end
    if force then   -- one count for everything this would endanger
        local all, total = {}, 0
        for _, l in ipairs(found) do
            for id in pairs(M._pull(l).risk) do
                if not all[id] then all[id], total = true, total + 1 end
            end
        end
        if total > 0 and risk ~= total then
            force = false
            problem('not forced: risk_units must be the number of units the waiting levers list, each counted once')
        end
    end
    for _, l in ipairs(found) do
        if alert and not in_alert_burrow(lever_tile(l)) then
            problem(('lever %d is outside the alert burrow: nobody sheltering there may pull it'):format(l.id))
        end
        local r, e = pull({ id = l.id, to = 'raise', now = true, force = force,
            risk_units = force and M._pull(l).at_risk or nil }, ctx)
        if r then
            out.bridges[#out.bridges + 1] = { lever = l.id, bridges = r.bridges, queued = r.queued }
        elseif e:find('would endanger', 1, true) then
            out.waiting[#out.waiting + 1] = ('lever %d not pulled: %s'):format(l.id, e)
        else
            problem(('lever %d: %s'):format(l.id, e))
        end
    end
    if post then
        local station = require('dfctl.ops.military')['military.station']
        for _, s in ipairs(squad_rows(ctx)) do
            if s.members > 0 then
                local r, e = station({ squad_id = s.id, x = post.x, y = post.y, z = post.z }, ctx)
                if r then out.squads[#out.squads + 1] = s.id else problem(('squad %d not stationed: %s'):format(s.id, e)) end
            end
        end
    end
    return out
end

-- Can a flyer get from open sky to this tile with these tiles shut?
local function air_way(start, shut)
    local S = df.tiletype_shape
    local function open(x, y, z)
        local s = shape_at(x, y, z)
        return s ~= nil and s ~= S.WALL and s ~= S.FORTIFICATION
    end
    local queue, seen, head = { start }, { [key(start.x, start.y, start.z)] = true }, 1
    while queue[head] and head <= LIMIT do
        local n = queue[head]
        head = head + 1
        local d = dfhack.maps.getTileFlags(n.x, n.y, n.z)
        if d and d.outside then return n end
        for _, o in ipairs({ { 1, 0, 0 }, { -1, 0, 0 }, { 0, 1, 0 }, { 0, -1, 0 }, { 0, 0, 1 }, { 0, 0, -1 } }) do
            local x, y, z = n.x + o[1], n.y + o[2], n.z + o[3]
            local k = key(x, y, z)
            if not seen[k] and not shut[k] and x >= 0 and y >= 0 and z >= 0
                    and dfhack.maps.isTileVisible(x, y, z) and open(x, y, z) then
                local pass = true
                if o[3] ~= 0 then   -- between levels there must be no floor in the way
                    local high = shape_at(x, y, math.max(z, n.z))
                    pass = high == S.EMPTY or high == S.RAMP_TOP or high == S.STAIR_DOWN or high == S.STAIR_UPDOWN
                end
                if pass then
                    seen[k] = true
                    queue[#queue + 1] = { x = x, y = y, z = z }
                end
            end
        end
    end
end

M["fort.readiness"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local gaps = {}
    local function gap(text) gaps[#gaps + 1] = text end
    local found, all, had = bridge_levers(), {}, {}
    for _, l in ipairs(found) do
        for _, b in ipairs(bridges_of(l)) do
            if not had[b.id] and built(b) then had[b.id] = true; all[#all + 1] = b end
        end
    end
    if #all == 0 then gap('no lever-linked bridge: the fort cannot be sealed')
    elseif #all == 1 then gap('only one bridge: a second one makes an airlock and a spare') end
    local pop, soldiers, bare = 0, 0, 0
    local missing = require('dfctl.ops.attention')._missing_gear
    for _, u in ipairs(dfhack.units.getCitizens()) do
        if not dfhack.units.isResident(u) then pop = pop + 1 end
        if u.military.squad_id >= 0 then
            soldiers = soldiers + 1
            if missing(u) then bare = bare + 1 end
        end
    end
    if soldiers * 5 < pop then gap(('%d soldiers for %d dwarves: aim for about 1 in 5'):format(soldiers, pop)) end
    if bare > 0 then gap(('%d soldier(s) lack weapon or armour'):format(bare)) end
    local small, big
    for _, s in ipairs(squad_rows(ctx)) do
        if s.members == 1 then small = s.id end
        if s.members >= 4 then big = s.id end
    end
    if small and big then gap(('squad %d has one member while squad %d is large: even them out'):format(small, big)) end
    if #alert_burrows() == 0 then gap('no civilian alert burrow (burrow.civalert)') end
    for _, l in ipairs(found) do
        if #alert_burrows() > 0 and not in_alert_burrow(lever_tile(l)) then
            gap(('lever %d is outside the alert burrow'):format(l.id))
        end
    end
    if #all > 0 then
        local start, shut = lever_tile(found[1]), raised_tiles(all)
        local size_x, size_y = dfhack.maps.getTileSize()
        local walk
        flood(start, shut, function(x, y, _, _, node)
            if x == 0 or y == 0 or x == size_x - 1 or y == size_y - 1 then walk = node end
            return walk ~= nil
        end)
        if walk then
            local way = corners(walk)
            gap(('with every bridge up, enemies can still walk to lever %d (fort.design_secure; way in ends %s)'):format(
                found[1].id, way[#way]))
        end
        local sky = air_way(start, shut)
        if sky then
            gap(('with every bridge up, flyers can still get to lever %d from open sky at %d,%d,%d: roof it'):format(
                found[1].id, sky.x, sky.y, sky.z))
        end
    end
    local bridges = {}
    for _, l in ipairs(found) do
        for _, st in ipairs(M._bridge_states(l)) do
            bridges[#bridges + 1] = { lever = l.id, lever_name = lever_name(l), id = st.id,
                raised_now = st.raised_now, will_be_raised = st.will_be_raised }
        end
    end
    return { gaps = gaps, bridges = bridges }
end

-- The override for a bridge action: force=true, and for lives at risk risk_units=N.
function M._override(args)
    local force, fe = util.bool_arg(args.force, 'force', false)
    if force == nil then return nil, nil, fe end
    local risk
    if args.risk_units ~= nil then
        local e
        risk, e = util.integer(args.risk_units, 'risk_units', { min = 0 }); if not risk then return nil, nil, e end
    end
    return force, risk
end

-- What pulling this lever to raise its bridges would do to the fort's own dwarves.
-- Returns nil when it raises nothing.
function M._pull(lever)
    local raising = {}
    for _, s in ipairs(M._bridge_states(lever)) do
        if not s.will_be_raised then raising[#raising + 1] = df.building.find(s.id) end
    end
    local start = lever_tile(lever)
    local group = dfhack.maps.getWalkableGroup(xyz2pos(start.x, start.y, start.z))
    local on_bridge, outside, at, risk = {}, {}, {}, {}
    local function near(u)
        local x, y, z = dfhack.units.getPosition(u)
        for _, b in ipairs(raising) do
            if z == b.z and x >= b.x1 - 1 and x <= b.x2 + 1 and y >= b.y1 - 1 and y <= b.y2 + 1 then return true end
        end
    end
    -- anyone but an enemy can be crushed: pets, visitors and merchants too
    for _, u in ipairs(df.global.world.units.active) do
        if dfhack.units.isAlive(u) and dfhack.units.isVisible(u) and not dfhack.units.isDanger(u) and near(u) then
            on_bridge[#on_bridge + 1] = util.utf8(dfhack.units.getReadableName(u))
            risk[u.id] = true
        end
    end
    for _, u in ipairs(dfhack.units.getCitizens()) do
        local x, y, z = dfhack.units.getPosition(u)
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
    for id, name in pairs(outside) do
        shut_out[#shut_out + 1] = name
        risk[id] = true
    end
    table.sort(shut_out)
    table.sort(on_bridge)
    local count = 0
    for _ in pairs(risk) do count = count + 1 end
    return { raises = #raising > 0, on_or_beside = on_bridge, shut_out = shut_out, nearest = nearest,
        risk = risk, at_risk = count }
end

M._meta = {
    ["fort.lockdown"] = { read = false, description = "Under attack: sound the civilian alert, raise every lever-linked bridge, and (with x,y,z) station every squad there. Safe to repeat. A lever that would crush or shut out anyone is left in waiting: let time pass and repeat. Only to accept the loss: force=true risk_units=N, N the units listed", params = { "x", "y", "z", "force=false", "risk_units=N" } },
    ["fort.readiness"] = { read = true, description = "Every lever-linked bridge and whether it is up, and the gaps in the fort's defences: bridges, soldiers, gear, alert burrow, ways in on foot or by air with the bridges up" },
    ["fort.design_secure"] = { read = true, description = "Tests the DESIGN of the defences, not whether the fort is sealed now: IF the bridges were raised, could anything walk from the map edge to x,y,z (a tile inside)? bridges_now says which are actually up. Shows the way in, and whether each lever is inside and how far. assume_raised= bridge ids (default: every lever-linked bridge)", params = { "x", "y", "z", "assume_raised=[ids]" } },
}

return M
