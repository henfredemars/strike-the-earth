-- Designs drawn as text: check one for faults, then dig and build it in stages.
local util = require('dfctl.util')
local utils = require('utils')
local M = {}

local STAIRS = { ['>'] = 'downstair', ['<'] = 'upstair', ['X'] = 'updownstair' }
local SHELL = { W = 'Wall', F = 'Fortification' }
local FURNITURE = { B = 'Bed', D = 'Door', A = 'Table', C = 'Chair', N = 'Cabinet', O = 'Box', K = 'Coffin' }
-- what world.map draws for ground that is left alone
local KEEP = { ['#'] = true, [' '] = true, ['?'] = true, ['-'] = true, ['"'] = true, ['T'] = true,
    ['v'] = true, ['@'] = true }
local PLAN_DIR = '/opt/df-run/plans'
-- what is made for a drawing when the fort is short of it: the item, and where it can be made
local WOOD, STONE = { shop = 'Carpenters', material_category = { 'wood' } }, { shop = 'Masons', material = 'INORGANIC' }
local MAKE = {
    Bed = { item = 'BED', job = 'ConstructBed', WOOD },
    Door = { item = 'DOOR', job = 'ConstructDoor', STONE, WOOD },
    Table = { item = 'TABLE', job = 'ConstructTable', STONE, WOOD },
    Chair = { item = 'CHAIR', job = 'ConstructThrone', STONE, WOOD },
    Cabinet = { item = 'CABINET', job = 'ConstructCabinet', STONE, WOOD },
    Box = { item = 'BOX', job = 'ConstructChest', STONE, WOOD },
    Coffin = { item = 'COFFIN', job = 'ConstructCoffin', STONE, WOOD },
    mechanism = { item = 'TRAPPARTS', job = 'ConstructMechanisms', { shop = 'Mechanics', material = 'INORGANIC' } },
}
local AROUND = { { -1, -1 }, { 0, -1 }, { 1, -1 }, { -1, 0 }, { 1, 0 }, { -1, 1 }, { 0, 1 }, { 1, 1 } }

local function key(x, y) return x .. ',' .. y end
local function at(x, y) return ('(%d,%d)'):format(x, y) end

local function some(list)
    local head = {}
    for i = 1, math.min(#list, 6) do head[i] = list[i] end
    return table.concat(head, ' ') .. (#list > 6 and (' and %d more'):format(#list - 6) or '')
end

---------------------------------------------------------------- the drawing

-- By world and site: the save folder's name changes as the game rotates autosaves.
local function fort_prefix()
    local world = util.translate_name(df.global.world.world_data.name)
    return ('%s-%d-'):format((world:gsub('[^%w]+', '_')), df.global.plotinfo.site_id)
end

local function path_for(name) return PLAN_DIR .. '/' .. fort_prefix() .. name .. '.json' end

local function save(plan)
    dfhack.filesystem.mkdir_recursive(PLAN_DIR)
    local copy = {}
    for k, v in pairs(plan) do if k ~= 'saved' then copy[k] = v end end
    return util.write_file(path_for(plan.name), util.json.encode(copy))
end

-- The drawing given now, or the one saved under this name.
local function load(args)
    local name, e = util.str(args.name, 'name', { minlen = 1, maxlen = 40 }); if not name then return nil, e end
    if not name:match('^[%w_-]+$') then return nil, 'name may hold only letters, digits, - and _' end
    if args.rows == nil then
        local ok, saved = pcall(util.read_json, path_for(name))
        if not ok or type(saved) ~= 'table' then
            return nil, ('no saved plan "%s": give x, y, z and rows'):format(name)
        end
        saved.saved = true
        return saved
    end
    if type(args.rows) ~= 'table' or #args.rows == 0 then return nil, 'rows must be a list of strings' end
    local pos; pos, e = util.pos(args); if not pos then return nil, e end
    local raise = args.raise or {}
    if type(raise) ~= 'table' then return nil, 'raise must be like {"1":"east"}' end
    local rows, width = {}, 0
    for i, r in ipairs(args.rows) do rows[i] = tostring(r); width = math.max(width, #rows[i]) end
    if #rows > 100 or width > 100 then return nil, 'a drawing is at most 100x100' end
    return { name = name, x = pos.x, y = pos.y, z = pos.z, rows = rows, raise = raise }
end

-- The room a bed is alone in: a rectangle of the drawing, closed off by a door.
local function bedroom(tiles, bed)
    local seen, queue, door, beds = { [key(bed.x, bed.y)] = true }, { { bed.x, bed.y } }, false, 0
    local x1, y1, x2, y2 = bed.x, bed.y, bed.x, bed.y
    local head = 1
    while head <= #queue do
        local x, y = queue[head][1], queue[head][2]
        head = head + 1
        if #queue > 100 then return nil end
        if tiles[key(x, y)].ch == 'B' then beds = beds + 1 end
        x1, y1, x2, y2 = math.min(x1, x), math.min(y1, y), math.max(x2, x), math.max(y2, y)
        for _, d in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
            local nx, ny = x + d[1], y + d[2]
            local t = tiles[key(nx, ny)]
            if t and t.ch == 'D' then door = true
            elseif t and SHELL[t.ch] then -- a wall of the room
            elseif t and not seen[key(nx, ny)] then
                seen[key(nx, ny)] = true
                queue[#queue + 1] = { nx, ny }
            end
        end
    end
    local w, h = x2 - x1 + 1, y2 - y1 + 1
    if door and beds == 1 and w * h == #queue then return { x = x1, y = y1, width = w, height = h } end
end

-- Tiles to be dug or built, and the things to put on them.
-- Turn the drawing's characters into: tiles (by position), the same tiles in order,
-- the things to build, and lever-to-bridge links. Digits mark bridge tiles, a-d the
-- levers for bridges 1-4 (hence byte - 96), and M the trade depot; multi-tile
-- things must come out as filled rectangles.
local function parse(plan, problems)
    local tiles, order, groups, levers, singles = {}, {}, {}, {}, {}
    local unknown = {}
    for j, row in ipairs(plan.rows) do
        for i = 1, #row do
            local ch = row:sub(i, i)
            local x, y = plan.x + i - 1, plan.y + j - 1
            if not KEEP[ch] then
                local t = { x = x, y = y, ch = ch }
                if ch == '.' or ch == '^' or STAIRS[ch] or SHELL[ch] then
                elseif FURNITURE[ch] then
                    singles[#singles + 1] = { type = FURNITURE[ch], x = x, y = y }
                elseif ch == 'M' or ch:match('[1-4]') then
                    groups[ch] = groups[ch] or {}
                    table.insert(groups[ch], t)
                elseif ch == 'L' or ch:match('[a-d]') then
                    levers[#levers + 1] = { x = x, y = y, bridge = ch ~= 'L' and tostring(ch:byte() - 96) or nil }
                else
                    unknown[#unknown + 1] = ch .. ' ' .. at(x, y)
                    t = nil
                end
                if t then
                    tiles[key(x, y)] = t
                    order[#order + 1] = t
                end
            end
        end
    end
    if #unknown > 0 then problems[#problems + 1] = 'unknown character: ' .. some(unknown) end

    local items, bridges = {}, {}
    local function rectangle(cells)
        local x1, y1, x2, y2 = math.huge, math.huge, -1, -1
        for _, c in ipairs(cells) do
            x1, y1 = math.min(x1, c.x), math.min(y1, c.y)
            x2, y2 = math.max(x2, c.x), math.max(y2, c.y)
        end
        local w, h = x2 - x1 + 1, y2 - y1 + 1
        return w * h == #cells, x1, y1, w, h
    end
    local ids = {}
    for ch in pairs(groups) do ids[#ids + 1] = ch end
    table.sort(ids)
    for _, ch in ipairs(ids) do
        local full, x, y, w, h = rectangle(groups[ch])
        if ch == 'M' then
            if full and w == 5 and h == 5 then items[#items + 1] = { type = 'TradeDepot', x = x, y = y, w = 5, h = 5 }
            else problems[#problems + 1] = 'the depot (M) must be one filled 5x5 block, at ' .. at(x, y) end
        elseif full then
            local default = w < h and 'east' or 'north'
            local b = { type = 'Bridge', id = ch, x = x, y = y, w = w, h = h, raise = plan.raise[ch] or default }
            items[#items + 1] = b
            bridges[ch] = b
        else
            problems[#problems + 1] = ('bridge %s must be a filled rectangle, at %s'):format(ch, at(x, y))
        end
    end
    local links = {}
    for _, l in ipairs(levers) do
        local item = { type = 'Lever', x = l.x, y = l.y, name = l.bridge and (plan.name .. ' bridge ' .. l.bridge) or nil }
        items[#items + 1] = item
        if l.bridge then
            if bridges[l.bridge] then links[#links + 1] = { lever = item, bridge = bridges[l.bridge] }
            else problems[#problems + 1] = ('lever %s has no bridge %s'):format(string.char(96 + l.bridge), l.bridge) end
        end
    end
    for _, s in ipairs(singles) do
        if s.type == 'Bed' then s.room = bedroom(tiles, s) end
        items[#items + 1] = s
    end
    return tiles, order, items, links
end

---------------------------------------------------------------- the ground

-- What the player can see of a tile; 'unknown' when undiscovered.
local function ground(x, y, z)
    local flags = dfhack.maps.getTileFlags(x, y, z)
    if not flags then return 'off' end
    if flags.hidden then return 'unknown', flags end
    local tt = dfhack.maps.getTileType(x, y, z)
    local attrs = df.tiletype.attrs[tt]
    if flags.flow_size > 0 then return util.is_magma(flags.liquid_type) and 'magma' or 'water', flags end
    local shape = df.tiletype_shape[attrs.shape] or ''
    if attrs.material == df.tiletype_material.ROOT and shape == 'WALL' then return 'root', flags end
    if tostring(df.tiletype[tt]):find('TreeTrunk', 1, true) then return 'tree', flags end
    if shape == 'WALL' or shape == 'FORTIFICATION' then return 'rock', flags end
    if shape == 'RAMP' then return 'ramp', flags end
    if shape:find('^STAIR') then return 'stair', flags end
    if shape == 'EMPTY' or shape == 'RAMP_TOP' or shape == 'ENDLESS_PIT' then return 'open', flags end
    if shape == 'BOULDER' then return 'boulder', flags end
    return 'floor', flags
end

local function building_at(x, y, z)
    local ok, b = pcall(dfhack.buildings.findAtTile, { x = x, y = y, z = z })
    if not ok or not b or b:getType() == df.building_type.Stockpile or b:getType() == df.building_type.Civzone then
        return nil
    end
    return b
end

-- Rock that can be smoothed where it stands; soil and built walls can't.
local function smoothable(x, y, z)
    local m = df.tiletype.attrs[dfhack.maps.getTileType(x, y, z)].material
    local t = df.tiletype_material
    return m == t.STONE or m == t.MINERAL or m == t.FEATURE or m == t.LAVA_STONE or m == t.FROZEN_LIQUID
end

-- What a wall (W) or fortification (F) tile needs next: nil when it is there,
-- else 'dig', 'smooth', 'carve', 'build' or 'unseen'.
local function shell_step(t, z)
    local g = ground(t.x, t.y, z)
    if g == 'unknown' then return 'unseen' end
    if g == 'rock' then
        local tt = dfhack.maps.getTileType(t.x, t.y, z)
        local attrs = df.tiletype.attrs[tt]
        local slit = df.tiletype_shape[attrs.shape] == 'FORTIFICATION'
        if t.ch == 'W' then
            if not slit then return nil end
            return 'blocked'
        end
        if slit then return nil end
        if attrs.special == df.tiletype_special.SMOOTH then return 'carve' end
        return smoothable(t.x, t.y, z) and 'smooth' or 'dig'
    end
    return 'build'
end

-- Is the drawn thing already there?
local function existing(item, z)
    local b = building_at(item.x, item.y, z)
    if not b then return nil end
    local t = df.building_type[b:getType()]
    local want = item.type == 'Lever' and 'Trap' or item.type
    return t == want and b.x1 == item.x and b.y1 == item.y and b or nil, b
end

-- Check a parsed drawing against the map. `problems` stop plan.apply; `notes` are
-- things to know that may well be intended. Also sets t.ground and t.dig on each
-- tile and returns how many tiles need digging.
local function inspect(plan, problems, notes, tiles, order, items)
    local z = plan.z
    local bad, sky, joins, roofless = {}, {}, {}, {}
    local to_dig = 0
    for _, t in ipairs(order) do
        local g = ground(t.x, t.y, z)
        t.ground = g
        local where = at(t.x, t.y)
        if not SHELL[t.ch] and (g == 'floor' or g == 'boulder') and ground(t.x, t.y, z + 1) == 'open' then roofless[#roofless + 1] = where end
        local function fault(why) bad[why] = bad[why] or {}; table.insert(bad[why], where) end
        if g == 'off' then fault('outside the map')
        elseif g == 'water' or g == 'magma' then fault(g .. ' in the way')
        elseif g == 'open' then fault('no ground to stand on')
        elseif g == 'tree' then fault('a tree stands here: designate.trees first')
        elseif SHELL[t.ch] and g == 'root' then fault('tree roots where a wall goes: fell the tree first')
        elseif SHELL[t.ch] then
            local b = building_at(t.x, t.y, z)
            if b and b:getType() ~= df.building_type.Construction then
                fault(('a %s stands where a wall goes'):format(tostring(df.building_type[b:getType()])))
            elseif shell_step(t, z) == 'blocked' then fault('a fortification stands where W wants a wall')
            end
        elseif t.ch == '^' and (g == 'rock' or g == 'unknown') then fault('^ only keeps a ramp that is already there; ramps are not dug from a drawing')
        elseif g == 'root' then fault(('tree roots, which narrow the space: fell the trees above (designate.trees near each, with count=4: z=%d)'):format(z + 1))
        end
        local dig = t.ch ~= '^' and not SHELL[t.ch] and (g == 'rock' or g == 'unknown' or (STAIRS[t.ch] and g == 'floor'))
        t.dig = dig
        if dig then
            to_dig = to_dig + 1
            local above = ground(t.x, t.y, z + 1)
            if above == 'open' then sky[#sky + 1] = where end
        end
        if not SHELL[t.ch] and (g == 'rock' or g == 'unknown') then
            for _, d in ipairs(AROUND) do
                local x, y = t.x + d[1], t.y + d[2]
                local n = ground(x, y, z)   -- already open, whether or not the drawing covers it
                if n == 'floor' or n == 'ramp' or n == 'stair' or n == 'open' then joins[key(x, y)] = { x, y } end
            end
        end
    end
    local whys = {}
    for why in pairs(bad) do whys[#whys + 1] = why end
    table.sort(whys)
    for _, why in ipairs(whys) do problems[#problems + 1] = why .. ': ' .. some(bad[why]) end
    if #sky > 0 then problems[#problems + 1] = 'open to the level above after digging: ' .. some(sky) end

    if #roofless > 0 then
        notes[#notes + 1] = ('no roof over %s: fine at a way in; elsewhere floor it over (build.construction type=Floor z=%d)'):format(some(roofless), z + 1)
    end

    local open_to = {}
    for _, p in pairs(joins) do open_to[#open_to + 1] = p end
    table.sort(open_to, function(a, b) return a[2] < b[2] or (a[2] == b[2] and a[1] < b[1]) end)
    if #open_to > 0 then
        for i, p in ipairs(open_to) do open_to[i] = at(p[1], p[2]) end
        notes[#notes + 1] = 'the digging opens onto existing space at ' .. some(open_to)
    end

    for _, item in ipairs(items) do
        for x = item.x, item.x + (item.w or 1) - 1 do
            for y = item.y, item.y + (item.h or 1) - 1 do
                local b = building_at(x, y, z)
                if b and not existing(item, z) then
                    problems[#problems + 1] = ('a %s already stands at %s, where the %s goes'):format(
                        tostring(df.building_type[b:getType()]), at(x, y), item.type)
                    goto next_item
                end
            end
        end
        ::next_item::
    end
    return to_dig
end

-- With every bridge raised, can a walker get from the levers to open ground?
local function seal(plan, problems, tiles, items)
    local starts, blocked = {}, {}
    for _, it in ipairs(items) do
        if it.type == 'Bridge' then
            for x = it.x, it.x + it.w - 1 do
                for y = it.y, it.y + it.h - 1 do blocked[key(x, y)] = true end
            end
        elseif it.type == 'Lever' then
            starts[#starts + 1] = { it.x, it.y }
        end
    end
    if not next(blocked) or #starts == 0 then return end
    local z, seen, queue = plan.z, {}, {}
    for _, s in ipairs(starts) do seen[key(s[1], s[2])] = true; queue[#queue + 1] = s end
    local head, leaks = 1, {}
    while head <= #queue and #queue < 20000 do
        local x, y = queue[head][1], queue[head][2]
        head = head + 1
        local _, flags = ground(x, y, z)
        local out = flags and not flags.hidden and flags.outside
        if out then leaks[#leaks + 1] = at(x, y) end
        for _, d in ipairs(out and {} or AROUND) do
            local nx, ny = x + d[1], y + d[2]
            local k = key(nx, ny)
            if not seen[k] and not blocked[k] then
                if tiles[k] and SHELL[tiles[k].ch] then goto next_tile end
                local walk = tiles[k] ~= nil
                if not walk then
                    local n = ground(nx, ny, z)
                    walk = n == 'floor' or n == 'ramp' or n == 'stair' or n == 'boulder'
                end
                if walk then seen[k] = true; queue[#queue + 1] = { nx, ny } end
            end
            ::next_tile::
        end
    end
    if #leaks > 0 then
        problems[#problems + 1] = ('does not seal: with the bridges raised, the levers still reach open ground or a hole in the ceiling at %s (this level only is checked)'):format(some(leaks))
    end
end

-- Wagons are 3x3: can one drive from the depot to open ground?
local function wagon(plan, problems, tiles, items)
    local depot
    for _, it in ipairs(items) do if it.type == 'TradeDepot' then depot = it end end
    if not depot then return end
    local z, solid = plan.z, {}
    for _, it in ipairs(items) do
        if it.type ~= 'TradeDepot' and it.type ~= 'Bridge' then solid[key(it.x, it.y)] = true end
    end
    local function passable(x, y)
        local k = key(x, y)
        local t = tiles[k]
        if solid[k] or (t and (STAIRS[t.ch] or SHELL[t.ch])) then return false end
        local g = ground(x, y, z)
        if g == 'root' or g == 'water' or g == 'magma' or g == 'open' or g == 'tree' or g == 'off' then return false end
        if t then return true end
        local b = building_at(x, y, z)
        if b and b:getType() ~= df.building_type.Bridge and b:getType() ~= df.building_type.TradeDepot then return false end
        return g == 'floor' or g == 'ramp'
    end
    local function fits(x, y)
        local outside = true
        for dx = -1, 1 do
            for dy = -1, 1 do
                if not passable(x + dx, y + dy) then return false end
                local flags = dfhack.maps.getTileFlags(x + dx, y + dy, z)
                outside = outside and not flags.hidden and flags.outside
            end
        end
        return true, outside
    end
    local queue, seen = { { depot.x + 2, depot.y + 2, 0 } }, { [key(depot.x + 2, depot.y + 2)] = true }
    local head, far = 1, queue[1]
    while head <= #queue and #queue < 20000 do
        local x, y, n = table.unpack(queue[head])
        head = head + 1
        local ok, outside = fits(x, y)
        if ok then
            if outside then return end
            if n > far[3] then far = queue[head - 1] end
            for _, d in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
                local nx, ny = x + d[1], y + d[2]
                if not seen[key(nx, ny)] then
                    seen[key(nx, ny)] = true
                    queue[#queue + 1] = { nx, ny, n + 1 }
                end
            end
        end
    end
    problems[#problems + 1] = ('no 3-wide wagon route from the depot to open ground on this level; the furthest a wagon gets is %s'):format(at(far[1], far[2]))
end

-- Would the finished walls shut anyone in? Looks around each wall still to go up for
-- a space with no stair, no ramp and no end: this level only.
local function enclosed(plan, problems, tiles, order)
    local z = plan.z
    local function open(x, y)
        local t = tiles[key(x, y)]
        if t then
            if SHELL[t.ch] then return false end
            return true, STAIRS[t.ch] ~= nil
        end
        local g = ground(x, y, z)
        local way = g == 'stair' or g == 'ramp'
        return way or g == 'floor' or g == 'boulder', way
    end
    local seen, shut = {}, {}
    for _, w in ipairs(order) do
        if SHELL[w.ch] and shell_step(w, z) then
            for _, d in ipairs(AROUND) do
                local sx, sy = w.x + d[1], w.y + d[2]
                if open(sx, sy) and not seen[key(sx, sy)] then
                    local queue, head, out = { { sx, sy } }, 1, false
                    seen[key(sx, sy)] = queue
                    while head <= #queue and not out do
                        local x, y = queue[head][1], queue[head][2]
                        head = head + 1
                        local _, way = open(x, y)
                        out = way or #queue > 3000
                        for _, n in ipairs(AROUND) do
                            local nx, ny = x + n[1], y + n[2]
                            local k = key(nx, ny)
                            if open(nx, ny) then
                                -- joined to an area already searched: that one's answer stands
                                if seen[k] and seen[k] ~= queue then out = true
                                elseif not seen[k] then seen[k] = queue; queue[#queue + 1] = { nx, ny } end
                            end
                        end
                    end
                    if not out then shut[#shut + 1] = at(sx, sy) end
                end
            end
        end
    end
    if #shut > 0 then
        problems[#problems + 1] = ('walls would close in a space with no way out, which can trap the builder: at %s (leave a gap, a door (D) or stairs; force=true if meant)'):format(some(shut))
    end
end

-- Digging that no open ground leads to is never done.
local function cut_off(plan, notes, tiles, order)
    local z, seen, lost = plan.z, {}, {}
    for _, first in ipairs(order) do
        if first.dig and not seen[key(first.x, first.y)] then
            local queue, head, led = { first }, 1, false
            seen[key(first.x, first.y)] = true
            while head <= #queue do
                local t = queue[head]
                head = head + 1
                led = led or STAIRS[t.ch] ~= nil
                for _, d in ipairs(AROUND) do
                    local x, y = t.x + d[1], t.y + d[2]
                    local n = tiles[key(x, y)]
                    if n and n.dig then
                        if not seen[key(x, y)] then seen[key(x, y)] = true; queue[#queue + 1] = n end
                    else
                        local g = ground(x, y, z)
                        led = led or g == 'floor' or g == 'ramp' or g == 'stair' or g == 'boulder'
                    end
                end
            end
            if not led then lost[#lost + 1] = at(first.x, first.y) end
        end
    end
    if #lost > 0 then
        notes[#notes + 1] = 'nothing open leads to the digging at ' .. some(lost) .. ': unless stairs reach it from another level, add a way in'
    end
end

local function examine(plan)
    local problems, notes = {}, {}
    local tiles, order, items, links = parse(plan, problems)
    local to_dig = inspect(plan, problems, notes, tiles, order, items)
    seal(plan, problems, tiles, items)
    wagon(plan, problems, tiles, items)
    enclosed(plan, problems, tiles, order)
    cut_off(plan, notes, tiles, order)
    local unbuilt, unlinked = 0, 0
    for _, it in ipairs(items) do
        local b = existing(it, plan.z)
        it.building = b
        if not b or b:getBuildStage() < b:getMaxBuildStage() then unbuilt = unbuilt + 1 end
    end
    for _, l in ipairs(links) do
        local lever, bridge = l.lever.building, l.bridge.building
        if lever and bridge then
            for _, m in ipairs(lever.linked_mechanisms) do
                local ref = dfhack.items.getGeneralRef(m, df.general_ref_type.BUILDING_HOLDER)
                if ref and ref.building_id == bridge.id then l.done = true end
            end
        end
        if not l.done then unlinked = unlinked + 1 end
    end
    local walls = 0
    for _, t in ipairs(order) do
        if SHELL[t.ch] and shell_step(t, plan.z) then walls = walls + 1 end
    end
    local furniture = {}
    for _, it in ipairs(items) do
        if MAKE[it.type] and not it.building then furniture[it.type] = (furniture[it.type] or 0) + 1 end
    end
    local report = { name = plan.name, problems = problems, notes = notes, to_dig = to_dig,
        unbuilt = unbuilt, unlinked = unlinked, walls_left = walls > 0 and walls or nil, mechanisms_needed = 2 * unlinked,
        furniture = next(furniture) and furniture or nil }
    for _, it in ipairs(items) do
        if it.type == 'Lever' and not it.building then report.mechanisms_needed = report.mechanisms_needed + 1 end
    end
    return report, order, items, links
end

M["plan.check"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local plan, e = load(args); if not plan then return nil, e end
    return (examine(plan))
end

---------------------------------------------------------------- building it

-- Still waiting for buildingplan to give it its item: suspended, but nothing is wrong.
local function planned(b)
    local ok, bp = pcall(require, 'plugins.buildingplan')
    if not ok then return false end
    local found, yes = pcall(bp.isPlannedBuilding, b)
    return found and yes and true or false
end

local function plan_it(id)
    local ok, bp = pcall(require, 'plugins.buildingplan')
    local b = df.building.find(id)
    if ok and b and bp.isEnabled() then
        pcall(bp.addPlannedBuilding, b)
        pcall(bp.scheduleCycle)
    end
end

---------------------------------------------------------------- what has to be made

local function saved_plans()
    local prefix, out = fort_prefix(), {}
    for _, f in ipairs(dfhack.filesystem.listdir(PLAN_DIR) or {}) do
        if f:sub(1, #prefix) == prefix and f:match('%.json$') then
            local ok, plan = pcall(util.read_json, PLAN_DIR .. '/' .. f)
            if ok and type(plan) == 'table' then out[#out + 1] = plan end
        end
    end
    return out
end

-- Items not yet claimed: placed buildings still without one, and drawn things not yet placed,
-- over every unfinished drawing, so that two drawings don't count on the same spare.
local function needed()
    local need = {}
    local function add(kind, n) need[kind] = (need[kind] or 0) + n end
    for _, b in ipairs(df.global.world.buildings.all) do
        local t = df.building_type[b:getType()]
        if t == 'Trap' then t = 'mechanism' end
        if MAKE[t] and b:getBuildStage() < b:getMaxBuildStage() and (#b.jobs == 0 or #b.jobs[0].items == 0) then
            add(t, 1)
        end
    end
    for _, plan in ipairs(saved_plans()) do
        if not plan.done then
            local _, _, items, links = parse(plan, {})
            for _, it in ipairs(items) do
                it.building = existing(it, plan.z)
                if not it.building then
                    if it.type == 'Lever' then add('mechanism', 1)
                    elseif MAKE[it.type] then add(it.type, 1) end
                end
            end
            for _, l in ipairs(links) do
                local lever, bridge = l.lever.building, l.bridge.building
                local under_way = false
                if lever then
                    for _, job in ipairs(lever.jobs) do
                        under_way = under_way or job.job_type == df.job_type.LinkBuildingToTrigger
                    end
                    for _, m in ipairs(lever.linked_mechanisms) do
                        local ref = dfhack.items.getGeneralRef(m, df.general_ref_type.BUILDING_HOLDER)
                        under_way = under_way or (bridge ~= nil and ref ~= nil and ref.building_id == bridge.id)
                    end
                end
                if not under_way then add('mechanism', 2) end
            end
        end
    end
    return need
end

local function spare(kind)
    local want, n = df.item_type[MAKE[kind].item], 0
    for _, it in ipairs(df.global.world.items.other.IN_PLAY) do
        local f = it.flags
        if it:getType() == want and not (f.in_building or f.construction or f.forbid or f.dump or f.trader
                or f.removed or f.garbage_collect) then
            local ref = dfhack.items.getSpecificRef(it, df.specific_ref_type.JOB)
            local claimed = ref and ref.data.job.job_type == df.job_type.ConstructBuilding
            local mat = kind == 'Box' and dfhack.matinfo.decode(it)
            local bag = mat and not (mat.material.flags.IS_STONE or mat.material.flags.IS_METAL
                or mat.material.flags.WOOD or mat.material.flags.IS_GLASS)
            if not claimed and not bag then n = n + it:getStackSize() end
        end
    end
    return n
end

local function on_order(job)
    local n = 0
    for _, o in ipairs(df.global.world.manager_orders.all) do
        if o.job_type == df.job_type[job] and o.frequency == df.workquota_frequency_type.OneTime then
            n = n + o.amount_left
        end
    end
    return n
end

-- Order what these kinds are short of. Returns what was ordered, and notes on what is coming or can't be.
local function order_furniture(kinds, ctx)
    local need, shops = needed(), util.shop_counts()
    local ordered, notes = {}, {}
    local coming = false
    for _, kind in ipairs(util.sorted_keys(kinds)) do
        local make = MAKE[kind]
        local queued = on_order(make.job)
        local short = (need[kind] or 0) - spare(kind) - queued
        if short > 0 then
            local how
            for _, way in ipairs(make) do
                if shops[way.shop] then how = way break end
            end
            if not how then
                notes[#notes + 1] = ('short %d %s: build a %s workshop'):format(short, kind:lower(), make[1].shop)
            else
                local made, err = require('dfctl.ops.jobs')['workorder.add']({ order = { job = make.job,
                    amount_total = short, material = how.material, material_category = how.material_category } }, ctx)
                if made then
                    ordered[kind] = short
                    queued = queued + short
                else
                    notes[#notes + 1] = ('short %d %s: %s'):format(short, kind:lower(), tostring(err))
                end
            end
        end
        if queued > 0 then
            coming = true
            notes[#notes + 1] = ('%d %s on order'):format(queued, kind:lower())
        end
    end
    if coming and not dfhack.units.getUnitByNobleRole('manager') then
        notes[#notes + 1] = 'no manager, so orders will not run: nobles.assign position=MANAGER unit_id=UNIT'
    end
    return ordered, notes
end

-- Carry a drawing as far as it can go right now; run it again until done. Stages,
-- each waiting for what it depends on:
--   mark digging -> walls and fortifications once dug -> furniture, levers and
--   bridges on clear floor -> bedroom zones -> lever links -> order what is missing
-- Nothing blocks: each thing not yet possible is noted with wait(why), and the
-- reply lists those reasons with a count.
M["plan.apply"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local plan, e = load(args); if not plan then return nil, e end
    local force, ae = util.bool_arg(args.force, 'force', false)
    if force == nil then return nil, ae end
    local auto, au = util.bool_arg(args.auto, 'auto', false)
    if auto == nil then return nil, au end
    local ordering, oe = util.bool_arg(args.order, 'order', true)
    if ordering == nil then return nil, oe end
    local report, order, items, links = examine(plan)
    local confirm, ce = util.bool_arg(args.confirm, 'confirm', false)
    if confirm == nil then return nil, ce end
    if not auto and not (confirm or plan.confirm) then
        local lo, hi
        for _, t in ipairs(order) do
            if t.dig then
                lo = lo or { x = t.x, y = t.y, z = plan.z }
                hi = hi or { x = t.x, y = t.y, z = plan.z }
                lo.x, lo.y = math.min(lo.x, t.x), math.min(lo.y, t.y)
                hi.x, hi.y = math.max(hi.x, t.x), math.max(hi.y, t.y)
            end
        end
        local risks = lo and util.fluid_warnings(lo, hi) or {}
        if #risks > 0 then
            return nil, ('%s: %s. NOTHING was applied. If you have looked and still want it, repeat with confirm=true')
                :format(util.FLUID_REFUSED, table.concat(risks, '; '))
        end
    end
    local newly_confirmed = confirm and not plan.confirm
    if confirm then plan.confirm = true end
    if newly_confirmed and plan.saved then save(plan) end
    if not plan.saved then
        if #report.problems > 0 and not force then
            return nil, 'not applied; fix these or give force=true: ' .. table.concat(report.problems, '; ')
        end
        local saved, why = save(plan)
        if not saved then return nil, 'could not save the plan: ' .. tostring(why) end
    end
    local z, waiting = plan.z, {}
    local function wait(why) waiting[why] = (waiting[why] or 0) + 1 end

    for _, t in ipairs(order) do
        if t.ground == 'root' then wait('tree roots in the way') end
    end

    -- Neighbouring tiles of a row with the same mode are marked in one call.
    local designate = require('dfctl.ops.designate')['designate.rect']
    local marked, run = 0, nil
    local function mark()   -- one call for each stretch of a row
        if not run then return end
        local _, err = designate({ x1 = run.x, y1 = run.y, z1 = z, x2 = run.x + run.n - 1, y2 = run.y, z2 = z,
            mode = run.mode, check_reachability = false, confirm = plan.confirm }, ctx)
        if err then wait(err) else marked = marked + run.n end
        run = nil
    end
    -- a miner who takes a job clears the mark, so a queued dig counts as marked
    local digs = {}
    for _, job in utils.listpairs(df.global.world.jobs.list) do
        local kind = df.job_type[job.job_type]
        if job.pos.z == z and (kind:find('^Dig') or kind:find('^Carve.*[Ss]tair') or kind == 'CarveRamp') then
            digs[key(job.pos.x, job.pos.y)] = true
        end
    end
    for _, t in ipairs(order) do
        -- auto=true (the turn loop's calls) never re-marks a tile: an unmarked one was
        -- probably cancelled on purpose or for damp, and marking it again would loop.
        if t.dig then
            wait('tiles still to be dug')
            local unmarked = dfhack.maps.getTileFlags(t.x, t.y, z).dig == df.tile_dig_designation.No
                and not digs[key(t.x, t.y)]
            if unmarked and auto then
                wait(('tiles no longer marked for digging (damp? see the notices); plan.apply name=%s marks them again'):format(plan.name))
            elseif unmarked then
                local mode = STAIRS[t.ch] or 'mine'
                if run and (run.y ~= t.y or run.x + run.n ~= t.x or run.mode ~= mode) then mark() end
                run = run or { x = t.x, y = t.y, n = 0, mode = mode }
                run.n = run.n + 1
            end
        end
    end
    mark()

    local build = require('dfctl.ops.build')

    -- Walls and fortifications come after the digging, so nobody is walled off from it.
    local digging = waiting['tiles still to be dug'] ~= nil
    local walled = 0
    local function job_at(x, y)
        for _, job in utils.listpairs(df.global.world.jobs.list) do
            if job.pos.x == x and job.pos.y == y and job.pos.z == z then return true end
        end
    end
    local function order_mark(t, mode)
        local flags = dfhack.maps.getTileFlags(t.x, t.y, z)
        local set = mode == 'mine' and flags.dig ~= df.tile_dig_designation.No or mode ~= 'mine' and flags.smooth ~= 0
        if set or job_at(t.x, t.y) then return true end
        local _, err = designate({ x1 = t.x, y1 = t.y, z1 = z, x2 = t.x, y2 = t.y, z2 = z,
            mode = mode, check_reachability = false, confirm = plan.confirm }, ctx)
        if err then wait(err) else marked = marked + 1 end
        return not err
    end
    for _, t in ipairs(order) do
        if SHELL[t.ch] then
            local step = shell_step(t, z)
            local name = SHELL[t.ch]:lower()
            local b = building_at(t.x, t.y, z)
            if not step then -- there already
            elseif b then
                local job = #b.jobs > 0 and b.jobs[0]
                wait(planned(b) and (name .. ' placed, waiting for material')
                    or job and job.flags.suspend and ('%s is suspended (something in the way?): jobs.suspend id=%d suspended=false'):format(name, job.id)
                    or (name .. ' placed, not yet built'))
            elseif digging then wait(name .. ' waits for the digging')
            elseif step == 'unseen' then wait(name .. ' waits: its tile is not discovered yet')
            elseif step == 'blocked' then wait(name .. ': a fortification stands there')
            elseif step == 'smooth' then
                order_mark(t, 'smooth')
                wait('stone being smoothed for a fortification')
            elseif step == 'carve' then
                order_mark(t, 'fortification')
                wait('fortification being carved')
            elseif step == 'dig' then
                -- soil can't be carved: dig it out, then build. Once only, unless asked again.
                plan.dug = plan.dug or {}
                if not (auto and plan.dug[key(t.x, t.y)]) and order_mark(t, 'mine') then
                    plan.dug[key(t.x, t.y)] = true
                    save(plan)
                end
                wait('soil being dug out for a fortification')
            elseif ground(t.x, t.y, z) ~= 'floor' and ground(t.x, t.y, z) ~= 'boulder' then
                wait(name .. ' waits for its floor to be clear')
            else
                ctx.will_wait = true
                local result, err = build['build.construction']({ type = SHELL[t.ch], x = t.x, y = t.y, z = z,
                    auto_reveal = false }, ctx)
                ctx.will_wait = nil
                if result then
                    walled = walled + 1
                    plan_it(result.id)
                    wait(name .. ' placed, not yet built')
                else
                    wait(name .. ': ' .. tostring(err))
                end
            end
        end
    end
    -- ctx.will_wait lets buildings be placed before their items exist; DFHack's
    -- buildingplan then holds them suspended until the items turn up.
    local placed, zoned = 0, 0
    ctx.will_wait = true   -- buildingplan holds each placement until its items exist
    for _, it in ipairs(items) do
        if not it.building then
            local ready, cut_off = true, false
            for x = it.x, it.x + (it.w or 1) - 1 do
                for y = it.y, it.y + (it.h or 1) - 1 do
                    local g = ground(x, y, z)
                    ready = ready and (g == 'floor' or g == 'boulder') and not building_at(x, y, z)
                end
            end
            -- a tile dug from the side can be floor before anyone can walk to it
            if ready and it.type ~= 'Bridge' and it.type ~= 'TradeDepot' then
                local at = { x = it.x, y = it.y, z = z }
                cut_off = true
                for _, start in ipairs(util.fort_start_positions()) do
                    if dfhack.maps.canWalkBetween(start, at) then cut_off = false break end
                end
            end
            if not ready then
                wait(it.type .. ' waits for its floor to be clear')
            elseif cut_off then
                wait(it.type .. ' waits until dwarves can walk to its tile')
            else
                local a = { x = it.x, y = it.y, z = z, width = it.w, height = it.h, auto_reveal = false }
                local result, err
                if it.type == 'Bridge' then
                    a.direction = it.raise
                    result, err = build['build.bridge'](a, ctx)
                elseif it.type == 'TradeDepot' then
                    result, err = build['build.trade_depot'](a, ctx)
                elseif it.type == 'Lever' then
                    a.type, a.name = 'Lever', it.name
                    result, err = build['build.trap'](a, ctx)
                else
                    a.type = it.type
                    result, err = build['build.furniture'](a, ctx)
                end
                if result then
                    placed = placed + 1
                    plan_it(result.id)
                    wait(it.type .. ' placed, not yet built')
                else
                    wait(it.type .. ': ' .. tostring(err))
                end
            end
        elseif it.building:getBuildStage() < it.building:getMaxBuildStage() then
            local job = #it.building.jobs > 0 and it.building.jobs[0]
            if planned(it.building) then
                wait(it.type .. ' placed, waiting for its item')
            else
                wait(it.type .. (job and job.flags.suspend and ' is suspended: short of materials, or something in the way'
                    or ' placed, not yet built'))
            end
        elseif it.room and #(dfhack.buildings.findCivzonesAt({ x = it.x, y = it.y, z = z }) or {}) == 0 then
            local result, err = require('dfctl.ops.zone')['zone.create']({ type = 'Bedroom', x = it.room.x,
                y = it.room.y, z = z, width = it.room.width, height = it.room.height }, ctx)
            if result then zoned = zoned + 1 else wait('bedroom zone: ' .. tostring(err)) end
        end
    end

    ctx.will_wait = nil

    local queued = 0
    for _, l in ipairs(links) do
        if not l.done then
            local lever, bridge = l.lever.building, l.bridge.building
            if not (lever and bridge) then
                wait('a lever link waits for both ends to be built')
            else
                local result, err = build['build.link_lever']({ lever_id = lever.id, target_id = bridge.id,
                    auto_reveal = false }, ctx)
                if result then queued = queued + 1 end
                local under_way = result or tostring(err):find('already queued', 1, true)
                wait(under_way and 'lever link queued' or ('lever link: ' .. tostring(err)))
            end
        end
    end

    local ordered = {}
    if ordering then
        local kinds = {}
        for _, it in ipairs(items) do
            if not (it.building and it.building:getBuildStage() >= it.building:getMaxBuildStage()) then
                if it.type == 'Lever' then kinds.mechanism = true
                elseif MAKE[it.type] then kinds[it.type] = true end
            end
        end
        if report.unlinked > 0 then kinds.mechanism = true end
        if next(kinds) then
            local notes
            ordered, notes = order_furniture(kinds, ctx)
            for _, n in ipairs(notes) do wait(n) end
        end
    end

    if not next(waiting) and not plan.done then
        plan.done = true
        save(plan)
    end

    local list = {}
    for why, n in pairs(waiting) do list[#list + 1] = n > 1 and ('%s (%d)'):format(why, n) or why end
    table.sort(list)
    return { name = plan.name, marked = marked, placed = placed + walled, links_queued = queued,
        zoned = zoned, ordered = next(ordered) and ordered or nil,
        waiting = list, done = #list == 0, problems = report.problems,
        next = #list > 0 and ('after time has passed: plan.apply name=' .. plan.name) or nil }
end

M["plan.list"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local out = {}
    for _, plan in ipairs(saved_plans()) do out[#out + 1] = { name = plan.name, done = plan.done == true } end
    table.sort(out, function(a, b) return a.name < b.name end)
    return { plans = out }
end

M["plan.drop"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local name, e = util.str(args.name, 'name', { minlen = 1, maxlen = 40 }); if not name then return nil, e end
    if not name:match('^[%w_-]+$') or not os.remove(path_for(name)) then return nil, 'no saved plan "' .. name .. '"' end
    return { dropped = name, note = 'marks and buildings already placed stay' }
end

M._meta = {
    ["plan.check"] = { read = true, description = "Check a drawing for faults (digging, sky, tree roots, seal when bridges rise, wagon route to the depot) and count what is left", params = { "name", "x", "y", "z", "rows (first time)", "raise" } },
    ["plan.apply"] = { read = false, description = "Dig and build a drawing, as far as it can now, ordering missing furniture and zoning bedrooms; run again with just the name until done=true", params = { "name", "x", "y", "z", "rows (first time)", "raise", "force=false", "confirm=false (dig although water or magma is close)", "auto=false (place and link only; mark no digging)", "order=true (queue orders for missing furniture and mechanisms)" } },
    ["plan.list"] = { read = true, description = "Saved drawings for this fort and whether each is finished", params = {} },
    ["plan.drop"] = { read = false, description = "Forget a saved drawing, so turns stop carrying it on", params = { "name" } },
}

return M
