-- Shared helpers: argument checks, names, reachability, what the player can see,
-- and the few pieces of state kept in files between calls.
local M = {}

M.json = require('json')
M.run_dir = '/opt/df-run'

local function ensure_dir_of(path)
    -- Files live directly in /opt/df-run; no mkdir needed for normal use.
    return path
end

function M.read_file(path)
    local f, err = io.open(path, 'r')
    if not f then return nil, err end
    local s = f:read('*a')
    f:close()
    return s
end

function M.write_file(path, text)
    ensure_dir_of(path)
    local tmp = path .. '.tmp.' .. tostring(os.time()) .. '.' .. tostring(math.random(1, 1e6))
    local f, err = io.open(tmp, 'w')
    if not f then return nil, err end
    f:write(text)
    f:close()
    local ok, rerr = os.rename(tmp, path)
    if not ok then
        os.remove(tmp)
        return nil, rerr
    end
    return true
end

function M.read_json(path)
    local s, err = M.read_file(path)
    if not s then return nil, err end
    return M.json.decode(s)
end

function M.canon_number(v, name, opts)
    opts = opts or {}
    if type(v) == 'string' then v = tonumber(v) end
    if type(v) ~= 'number' or v ~= v or v == math.huge or v == -math.huge then
        return nil, ('%s must be a number'):format(name)
    end
    if opts.integer and v ~= math.floor(v) then
        return nil, ('%s must be an integer'):format(name)
    end
    if opts.min and v < opts.min then
        return nil, ('%s must be >= %s'):format(name, opts.min)
    end
    if opts.max and v > opts.max then
        return nil, ('%s must be <= %s'):format(name, opts.max)
    end
    return v
end

function M.integer(v, name, opts)
    opts = opts or {}
    opts.integer = true
    return M.canon_number(v, name, opts)
end

function M.number(v, name, opts)
    return M.canon_number(v, name, opts)
end

function M.bool(v, default)
    if v == nil then return default end
    if type(v) == 'boolean' then return v end
    if v == 1 or v == '1' or v == 'true' then return true end
    if v == 0 or v == '0' or v == 'false' then return false end
    return nil
end

function M.bool_arg(v, name, default)
    if v == nil then return default end
    local b = M.bool(v, nil)
    if b == nil then
        return nil, ('%s must be boolean (true/false); got %s'):format(name, tostring(v))
    end
    return b
end

function M.require_rect(pos, width, height, name)
    name = name or 'rectangle'
    local ok1, e1 = M.require_tile(pos, name .. ' origin')
    if not ok1 then return nil, e1 end
    local far = { x = pos.x + (width or 1) - 1, y = pos.y + (height or 1) - 1, z = pos.z }
    local ok2, e2 = M.require_tile(far, name .. ' far corner')
    if not ok2 then return nil, e2 end
    return true, far
end

function M.str(v, name, opts)
    opts = opts or {}
    if type(v) ~= 'string' then return nil, ('%s must be a string'):format(name) end
    if opts.minlen and #v < opts.minlen then
        return nil, ('%s must be at least %d characters'):format(name, opts.minlen)
    end
    if opts.maxlen and #v > opts.maxlen then
        return nil, ('%s must be at most %d characters'):format(name, opts.maxlen)
    end
    if opts.pattern and not v:match(opts.pattern) then
        return nil, ('%s has invalid characters'):format(name)
    end
    return v
end

-- Accept either {pos={x=,y=,z=}} / positional args or top-level x,y,z.
function M.pos(args, prefix, opts)
    opts = opts or {}
    prefix = prefix or ''
    local src = args
    if args.pos ~= nil and prefix == '' then src = args.pos end
    if type(src) ~= 'table' then return nil, (prefix .. 'pos must be an object with x,y,z') end
    local x, e = M.integer(src.x, prefix .. 'x')
    if not x then return nil, e end
    local y, e2 = M.integer(src.y, prefix .. 'y')
    if not y then return nil, e2 end
    local z = 0
    if not opts.no_z then
        local e3
        z, e3 = M.integer(src.z, prefix .. 'z')
        if not z then return nil, e3 end
    end
    if z < 0 or z > 300 then return nil, (prefix .. 'z out of range') end
    return { x = x, y = y, z = z }
end

function M.pos_str(p)
    return ('(%d,%d,%d)'):format(p.x or 0, p.y or 0, p.z or 0)
end

-- A tile's liquid_type is a boolean here, while df.tile_liquid.Magma is the
-- number 1: comparing the two calls all magma water.
function M.is_magma(liquid_type)
    return liquid_type == true or liquid_type == df.tile_liquid.Magma
end

-- Water or magma the player can see close to a dig: within FLUID_MARGIN tiles on
-- its own levels, and beside it on the level above and below. Unseen tiles are not
-- read, so this never gives away what is hidden.
local FLUID_MARGIN = 3
local SHALLOW_WATER = 2   -- water this deep or less is ignored; magma never is

-- Is there enough liquid on a tile to matter to digging there?
function M.risky_liquid(flags)
    return flags.flow_size > SHALLOW_WATER or (flags.flow_size > 0 and M.is_magma(flags.liquid_type))
end

function M.fluid_warnings(p1, p2)
    local found = {}
    for z = p1.z - 1, p2.z + 1 do
        local pad = (z >= p1.z and z <= p2.z) and FLUID_MARGIN or 1
        for x = p1.x - pad, p2.x + pad do
            for y = p1.y - pad, p2.y + pad do
                local f = dfhack.maps.isValidTilePos(x, y, z) and dfhack.maps.getTileFlags(x, y, z)
                if f and not f.hidden and M.risky_liquid(f) then
                    local magma = M.is_magma(f.liquid_type)
                    local kind = magma and 'MAGMA' or 'WATER'
                    local w = found[kind] or { n = 0, depth = 0 }
                    found[kind] = w
                    w.n = w.n + 1
                    -- report the deepest tile: that is the one worth looking at
                    if f.flow_size > w.depth then w.depth, w.at = f.flow_size, { x = x, y = y, z = z } end
                end
            end
        end
    end
    local out = {}
    for _, kind in ipairs({ 'MAGMA', 'WATER' }) do
        local w = found[kind]
        if w then
            out[#out + 1] = ('%s NEARBY: %d tile(s) close to this dig, up to %d/7 deep at %s. Digging into it floods '
                .. 'the fort; look with world.map first'):format(kind, w.n, w.depth, M.pos_str(w.at))
        end
    end
    return out
end

-- What a refusal for nearby liquid starts with; turn.py stops the turn on it.
M.FLUID_REFUSED = 'REFUSED, liquid nearby'

function M.require_map()
    if not dfhack.isWorldLoaded() then return nil, 'no world loaded' end
    if not dfhack.isMapLoaded() then return nil, 'no map loaded' end
    return true
end

function M.require_fort()
    local ok, err = M.require_map()
    if not ok then return nil, err end
    if not dfhack.world.isFortressMode() then return nil, 'not in fortress mode' end
    return true
end

function M.require_tile(p, name)
    name = name or 'position'
    if not dfhack.maps.isValidTilePos(p) then
        return nil, ('%s %s is outside the map'):format(name, M.pos_str(p))
    end
    local sx, sy, sz = dfhack.maps.getTileSize()
    if p.x < 0 or p.y < 0 or p.z < 0 or p.x >= sx or p.y >= sy or p.z >= sz then
        return nil, ('%s %s is outside the map (%dx%dx%d)'):format(name, M.pos_str(p), sx, sy, sz)
    end
    return true
end

function M.utf8(s)
    if type(s) ~= 'string' then return s end
    local ok, out = pcall(dfhack.df2utf, s)
    if ok and type(out) == 'string' then return out end
    return s
end

-- the English form of a name, as the game shows it
function M.english(name) return M.utf8(dfhack.translation.translateName(name, true)) end

function M.translate_name(name)
    if name == nil then return nil end
    local ok, s = pcall(dfhack.translation.translateName, name, true)
    if ok and type(s) == 'string' and #s > 0 then return M.utf8(s) end
    return nil
end

function M.fort_name()
    if not dfhack.isWorldLoaded() then return nil end
    local ok, site = pcall(dfhack.world.getCurrentSite)
    if ok and site and site.name then
        return M.translate_name(site.name)
    end
    return nil
end

function M.world_name()
    if not dfhack.isWorldLoaded() then return nil end
    local ok, data = pcall(function() return df.global.world.world_data end)
    if ok and data and data.name then return M.translate_name(data.name) end
    return nil
end

function M.unit_name(unit)
    if not unit then return nil end
    local ok, name = pcall(dfhack.units.getReadableName, unit)
    if ok and name and #name > 0 then return M.utf8(name) end
    ok, name = pcall(dfhack.units.getVisibleName, unit)
    if ok then return M.utf8(name) end
    return nil
end

function M.unit_by_id(id)
    id = tonumber(id)
    if not id then return nil end
    local ok, units = pcall(function() return df.global.world.units.all end)
    if not ok or not units then return nil end
    for i = 0, #units - 1 do
        local u = units[i]
        if u and u.id == id then return u end
    end
    return nil
end

function M.all_units()
    local ok, units = pcall(function() return df.global.world.units.all end)
    if not ok or not units then return {} end
    local out = {}
    for i = 0, #units - 1 do
        if units[i] then out[#out + 1] = units[i] end
    end
    return out
end

-- The words the unit's own sheet shows, never the counters behind them.
function M.unit_conditions(unit)
    local out = {}
    local c = unit.counters2
    if not c then return out end
    if c.thirst_timer > 50000 then out[#out + 1] = 'Dehydrated' elseif c.thirst_timer > 25000 then out[#out + 1] = 'Thirsty' end
    if c.hunger_timer > 75000 then out[#out + 1] = 'Starving' elseif c.hunger_timer > 50000 then out[#out + 1] = 'Hungry' end
    if c.sleepiness_timer > 57600 then out[#out + 1] = 'Drowsy' end
    return out
end

function M.unit_brief(unit)
    local okp, px, py, pz = pcall(dfhack.units.getPosition, unit)
    local pos = (okp and px ~= nil) and { x = px, y = py, z = pz } or nil
    local profession = nil
    pcall(function() profession = M.utf8(dfhack.units.getProfessionName(unit)) end)
    local squad_id = nil
    pcall(function() squad_id = unit.military.squad_id end)
    if squad_id == -1 then squad_id = nil end
    return {
        id = unit.id,
        name = M.unit_name(unit),
        race = (function()
            local ok, r = pcall(dfhack.units.getRaceName, unit)
            return ok and r or nil
        end)(),
        profession = profession,
        citizen = dfhack.units.isCitizen(unit),
        -- lives here but is not one of us: listed with citizens, cannot join a squad
        resident = dfhack.units.isResident(unit) and not dfhack.units.isCitizen(unit) or nil,
        alive = dfhack.units.isAlive(unit),
        dead = dfhack.units.isDead(unit),
        position = pos and { x = pos.x, y = pos.y, z = pos.z } or nil,
        squad_id = squad_id,
        dedicated = unit.flags4.only_do_assigned_jobs or nil,
        job = unit.job.current_job and M.utf8(dfhack.job.getName(unit.job.current_job)) or nil,
        conditions = (function()
            local list = M.unit_conditions(unit)
            return #list > 0 and table.concat(list, ', ') or nil
        end)(),
        mood = unit.mood >= 0 and df.mood_type[unit.mood] or nil,
    }
end


-- Return candidate citizen positions to use as pathing sources.
function M.fort_start_positions()
    local starts = {}
    if not dfhack.isMapLoaded() then return starts end
    local ok, citizens = pcall(dfhack.units.getCitizens)
    if ok and citizens then
        for _, u in ipairs(citizens) do
            if u and dfhack.units.isAlive(u) then
                local pok, x, y, z = pcall(dfhack.units.getPosition, u)
                if pok and x then starts[#starts + 1] = { x = x, y = y, z = z } end
            end
        end
    end
    if #starts == 0 then
        local all = df.global.world.buildings.all
        for i = 0, #all - 1 do
            local b = all[i]
            if b and b:getType() == df.building_type.Wagon and b.centerx then
                return { { x = b.centerx, y = b.centery, z = b.z } }
            end
        end
    end
    return starts
end

-- Return a reachable citizen position (or nil) to use as a pathing source.
function M.fort_start_pos()
    return M.fort_start_positions()[1]
end

-- Can a citizen reach `target` (or a tile adjacent to it) on foot?
-- Returns true[, access_pos] or false[, reason]. `target` may be a solid wall,
-- tree, or shrub; adjacent walkable tiles are tried.
-- Could a dwarf walk to this tile, or to one beside it? (Work on a wall is done
-- from next to it.) Without `start`, any citizen's position will do.
function M.reachable_from_fort(target, start)
    if not dfhack.isMapLoaded() then return false, 'no map loaded' end
    local starts
    if start then starts = { start } else starts = M.fort_start_positions() end
    if #starts == 0 then return false, 'no reachable start position' end
    local function try_from(src, pos)
        if not dfhack.maps.isValidTilePos(pos) then return false end
        local ok, res = pcall(dfhack.maps.canWalkBetween, src, pos)
        return ok and res == true
    end
    local neighbors = {
        { 0, 0 },
        { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 },
        { 1, 1 }, { 1, -1 }, { -1, 1 }, { -1, -1 },
    }
    for _, src in ipairs(starts) do
        for _, d in ipairs(neighbors) do
            local p = { x = target.x + d[1], y = target.y + d[2], z = target.z }
            if try_from(src, p) then return true, p end
        end
    end
    return false, 'unreachable'
end

function M.reveal(pos, center, highlight)
    if not dfhack.isMapLoaded() or not pos or not pos.x then return nil end
    local ok = pcall(dfhack.gui.revealInDwarfmodeMap,
        { x = pos.x, y = pos.y, z = pos.z }, center ~= false, highlight == true)
    return ok and true or nil
end

function M.auto_reveal(args, pos)
    if args and args.auto_reveal ~= nil then
        local enabled = M.bool(args.auto_reveal, true)
        if enabled == false then return nil end
    end
    return M.reveal(pos, true, false)
end

function M.placement_reachable(pos, width, height)
    width = width or 1
    height = height or 1
    for dx = 0, width - 1 do
        for dy = 0, height - 1 do
            local p = { x = pos.x + dx, y = pos.y + dy, z = pos.z }
            if dfhack.maps.isValidTilePos(p) and M.reachable_from_fort(p) then
                return true
            end
        end
    end
    return false
end

-- Which crops the game's farm plot menu offers. Only soil or muddy floor counts;
-- outdoors a tile's biome allows its seed plants, underground the cavern crops.
-- A plot offers what any of its tiles allows. Seeds in stock don't matter.
M.SEASONS = { 'SPRING', 'SUMMER', 'AUTUMN', 'WINTER' }

local FARM_SHAPES = { FLOOR = true, BOULDER = true, PEBBLES = true, SHRUB = true, SAPLING = true }

local function muddy(x, y, z)
    for _, ev in ipairs(dfhack.maps.getTileBlock(x, y, z).block_events) do
        if ev:getType() == df.block_square_event_type.material_spatter
            and ev.mat_type == df.builtin_mats.MUD and ev.amount[x % 16][y % 16] > 0 then
            return true
        end
    end
    return false
end

-- The plant flag a tile answers to, or nil if nothing can be planted on it.
-- Which crop-growing zone a tile counts as, or nil if nothing grows there: it needs
-- soil, grass or mud; underground is one zone, and above ground it is the biome's.
local function farm_flag(x, y, z)
    local tt = dfhack.maps.getTileType(x, y, z)
    if not tt then return nil end
    local attrs = df.tiletype.attrs[tt]
    if not FARM_SHAPES[df.tiletype_shape[attrs.shape]] then return nil end
    local material = df.tiletype_material[attrs.material]
    if not (material == 'SOIL' or material:find('^GRASS') or material == 'PLANT' or muddy(x, y, z)) then
        return nil
    end
    if dfhack.maps.getTileFlags(x, y, z).subterranean then return 'BIOME_SUBTERRANEAN_WATER' end
    local region = df.coord2d:new()
    region.x, region.y = dfhack.maps.getTileBiomeRgn(x, y, z)
    local biome = df.biome_type[dfhack.maps.getBiomeType(region)]
    region:delete()
    return 'BIOME_' .. biome
end

-- The set of flags under a rectangle. Empty means nothing can be planted there.
function M.farm_site(x, y, z, width, height)
    local site = {}
    for dx = 0, (width or 1) - 1 do
        for dy = 0, (height or 1) - 1 do
            local flag = farm_flag(x + dx, y + dy, z)
            if flag then site[flag] = true end
        end
    end
    return site
end

-- season is 0..3, or nil for any season
function M.crop_grows(plant, site, season)
    local f = plant.flags
    if not f.SEED or f.TREE then return false end
    if season then
        if not f[M.SEASONS[season + 1]] then return false end
    elseif not (f.SPRING or f.SUMMER or f.AUTUMN or f.WINTER) then
        return false
    end
    for flag in pairs(site) do
        local ok, here = pcall(function() return f[flag] end) -- some biomes have no plant flag
        if ok and here then return true end
    end
    return false
end

-- What grows at a site: the crops there are seeds for by name, the rest counted.
function M.farm_crops_at(site)
    local seeded = {}
    for _, it in ipairs(df.global.world.items.other.SEEDS) do
        local f = it.flags
        if not (f.trader or f.forbid or f.garbage_collect or f.removed)
            and dfhack.maps.isTileVisible(dfhack.items.getPosition(it)) then
            seeded[it.mat_index] = true
        end
    end
    local with_seeds, others = {}, 0
    local plants = df.global.world.raws.plants.all
    for i = 0, #plants - 1 do
        if M.crop_grows(plants[i], site) then
            if seeded[i] then
                with_seeds[#with_seeds + 1] = M.utf8(plants[i].name)
            else
                others = others + 1
            end
        end
    end
    return { with_seeds = with_seeds, without_seeds = others }
end

-- A sentence for why a crop was refused or a spot is no good for farming.
function M.farm_advice(site)
    if not next(site) then return 'no soil or muddy floor here' end
    local crops = M.farm_crops_at(site)
    if #crops.with_seeds > 0 then return 'with seeds in stock, this spot grows: ' .. table.concat(crops.with_seeds, ', ') end
    if crops.without_seeds > 0 then
        return ('no seeds in stock grow here (%d other crops would)'):format(crops.without_seeds)
    end
    return 'no crop grows on this ground (wrong biome)'
end

function M.find_plant(name)
    local plants = df.global.world.raws.plants.all
    local want = tostring(name or ''):lower():gsub('_', ' ')
    if want == '' then return nil, 'crop name is required' end
    for i = 0, #plants - 1 do
        local p = plants[i]
        local fields = {
            tostring(p.id or ''):lower():gsub('_', ' '),
            tostring(p.name or ''):lower(),
            tostring(p.name_plural or ''):lower(),
        }
        for _, f in ipairs(fields) do
            if f == want then return i, p end
        end
    end
    local matches = {}
    for i = 0, #plants - 1 do
        local p = plants[i]
        local id = tostring(p.id or ''):lower()
        local nm = tostring(p.name or ''):lower()
        if id:find(want, 1, true) or nm:find(want, 1, true) then
            matches[#matches + 1] = string.format('%s (#%d)', tostring(p.name or p.id), i)
            if #matches >= 8 then break end
        end
    end
    if #matches > 0 then
        return nil, 'crop name ambiguous or not exact: ' .. tostring(name) .. '; matches: ' .. table.concat(matches, ', ')
    end
    return nil, 'unknown crop/plant: ' .. tostring(name)
end

function M.round(v, places)
    places = places or 2
    local m = 10 ^ places
    return math.floor(v * m + 0.5) / m
end

function M.counts_by(iter, keyfn)
    local counts = {}
    for _, v in ipairs(iter) do
        local k = tostring(keyfn(v) or 'unknown')
        counts[k] = (counts[k] or 0) + 1
    end
    return counts
end

function M.sorted_keys(t)
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    return keys
end

function M.clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

function M.copy(t)
    if type(t) ~= 'table' then return t end
    local out = {}
    for k, v in pairs(t) do out[k] = M.copy(v) end
    return out
end

-- DF 53 specialized workshops are built only by dwarves with one of the
-- workshop's associated labors enabled (wiki: construction -> labors table).
-- Used to warn loudly when a placed workshop blueprint has no eligible builder.
local WORKSHOP_BUILDER_LABORS = {
    Carpenters = { 'CARPENTER' },
    Farmers = { 'PROCESS_PLANT', 'MILK', 'MAKE_CHEESE' },
    Masons = { 'MASON' },
    Craftsdwarfs = { 'STONE_CRAFT', 'WOOD_CRAFT', 'BONE_CARVE' },
    Jewelers = { 'CUT_GEM', 'ENCRUST_GEM' },
    MetalsmithsForge = { 'FORGE_WEAPON', 'FORGE_ARMOR', 'FORGE_FURNITURE', 'METAL_CRAFT' },
    MagmaForge = { 'FORGE_WEAPON', 'FORGE_ARMOR', 'FORGE_FURNITURE', 'METAL_CRAFT' },
    Bowyers = { 'BOWYER' },
    Mechanics = { 'MECHANIC' },
    Siege = { 'SIEGECRAFT' },
    Butchers = { 'BUTCHER' },
    Leatherworks = { 'LEATHER' },
    Tanners = { 'TANNER' },
    Clothiers = { 'CLOTHESMAKER' },
    Fishery = { 'FISH', 'CLEAN_FISH' },
    Still = { 'BREWER' },
    Loom = { 'WEAVER' },
    Quern = { 'MILLER' },
    Kennels = { 'ANIMALTRAIN', 'ANIMALCARE', 'TRAPPER' },
    Kitchen = { 'COOK' },
    Ashery = { 'POTASH_MAKING', 'LYE_MAKING' },
    Dyers = { 'DYER' },
    Millstone = { 'MECHANIC' },
}

function M.workshop_builder_labors(workshop_type)
    local req = WORKSHOP_BUILDER_LABORS[tostring(workshop_type or '')]
    if not req then return nil end
    local out = {}
    for i, v in ipairs(req) do out[i] = v end
    return out
end

-- Barrels, and tools made for food storage (large pots are TOOL items).
-- every tile of a rectangle, for a new stockpile, zone or building
function M.make_extents(width, height)
    local area = width * height
    local extents = df.reinterpret_cast(df.building_extents_type, df.new('uint8_t', area))
    for i = 0, area - 1 do extents[i] = 1 end
    return extents
end

function M.is_trader_item(item)
    local ok, v = pcall(function() return item.flags.trader end)
    return ok and v == true
end

function M.type_name(item)
    local ok, n = pcall(function() return df.item_type[item:getType()] end)
    if ok and type(n) == 'string' then return n end
    return tostring(item:getType())
end

function M.fort_entity()
    local gid = df.global.plotinfo.group_id
    if gid == nil or gid < 0 then return nil end
    return df.historical_entity.find(gid)
end

function M.is_food_container(item)
    local t = item:getType()
    if t == df.item_type.BARREL then return true end
    return t == df.item_type.TOOL and item:hasToolUse(df.tool_uses.FOOD_STORAGE)
end

-- Stock totals are only as good as the bookkeeper. Seen in the game: the top bar
-- shows "~90" while bookkeeper_precision is under 100, and exact counts from 100.
function M.stocks_are_exact()
    local ok, p = pcall(function() return df.global.plotinfo.nobles.bookkeeper_precision end)
    return not ok or p >= 100
end

-- Why totals are rounded and what to do about it; nil when they are exact.
function M.rounded_why()
    if M.stocks_are_exact() then return nil end
    local u = dfhack.units.getUnitByNobleRole('bookkeeper')
    if not u then
        return 'counts are rounded because nobody keeps the records: nobles.assign position=BOOKKEEPER unit_id=UNIT'
    end
    local who = M.unit_name(u) or ('unit ' .. u.id)
    for _, b in ipairs(df.global.world.buildings.other.ZONE_OFFICE) do
        if b.assigned_unit_id == u.id then
            return ('counts are rounded while %s works up the records; they get exact as that goes on, nothing else to do'):format(who)
        end
    end
    return ('counts are rounded because the bookkeeper, %s, has no office to keep records in: zone.create type=Office, then zone.assign_unit'):format(who)
end

-- A total as the player would see it: two figures, to the nearest ten at least.
-- Zero stays zero, and something never rounds away to nothing.
function M.approx(n)
    if n == 0 or M.stocks_are_exact() then return n end
    local step = 10
    while n >= step * 100 do step = step * 10 end
    return math.max(10, math.floor(n / step + 0.5) * step)
end

-- Finished workshops and furnaces, counted by kind.
function M.shop_counts()
    local n = {}
    for _, b in ipairs(df.global.world.buildings.all) do
        local t, name = b:getType(), nil
        if t == df.building_type.Workshop then
            local st = b:getSubtype()
            if st == df.workshop_type.Custom then
                local def = df.building_def.find(b:getCustomType())
                name = def and def.code
            else
                name = df.workshop_type[st]
            end
        elseif t == df.building_type.Furnace then
            name = df.furnace_type[b:getSubtype()]
        end
        if name and b:getBuildStage() >= b:getMaxBuildStage() then n[name] = (n[name] or 0) + 1 end
    end
    return n
end

-- A living animal of the fort's own: not a merchant's or a visitor's.
function M.is_fort_animal(u)
    return dfhack.units.isAlive(u) and not u.flags1.inactive and not u.flags1.merchant and not u.flags1.forest
        and dfhack.units.isAnimal(u) and dfhack.units.isFortControlled(u)
end

-- The pasture or pit zone an animal is assigned to, or nil.
function M.pasture_of(u)
    local ref = dfhack.units.getGeneralRef(u, df.general_ref_type.BUILDING_CIVZONE_ASSIGNED)
    -- built cages use the same link, and it can outlive the cage
    local b = ref and df.building.find(ref.building_id)
    return b and b:getType() == df.building_type.Civzone and b.id or nil
end

-- What an animal is good for, as far as its kind, sex and age say.
function M.animal_uses(u)
    local is, uses = dfhack.units, {}
    local function use(name, yes) if yes then uses[#uses + 1] = name end end
    use('grazer', is.isGrazer(u))
    use('milk', is.isMilkable(u) and is.isAdult(u))
    use('eggs', is.isEggLayer(u) and is.isFemale(u))
    use('war', is.isWar(u))
    use('hunting', is.isHunter(u))
    use('gelded', is.isGelded(u))
    return #uses > 0 and uses or nil
end

-- Whether a tile is sand, which glassmaking collects.
function M.tile_is_sand(x, y, z)
    local tt = dfhack.maps.getTileType(x, y, z)
    if not tt or df.tiletype.attrs[tt].material ~= df.tiletype_material.SOIL then return false end
    local info = require('tile-material').GetTileMat(x, y, z)
    return info ~= nil and info.inorganic ~= nil and info.inorganic.flags.SOIL_SAND == true
end

-- A squad's leader is whoever holds the post that commands it (militia commander
-- or captain). The game seats them; makeSquad does not, and a squad without one is
-- never handed ammunition. Returns true when the squad has a leader.
function M.seat_leader(s)
    local pos = s.positions[0]
    if pos.occupant >= 0 then return true end
    local e = M.fort_entity()
    for _, a in ipairs(e and e.positions.assignments or {}) do
        if a.squad_id == s.id and a.histfig >= 0 then
            local hf = df.historical_figure.find(a.histfig)
            local u = hf and df.unit.find(hf.unit_id)
            if not u or not dfhack.units.isAlive(u) or u.military.squad_id >= 0 then return false end
            pos.occupant = a.histfig
            u.military.squad_id, u.military.squad_position = s.id, 0
            u.uniform.pickup_flags.update = true
            return true
        end
    end
    return false
end

-- What one of a mood's demands reads as, e.g. "rough green glass" or "bone".
local function demand_name(d)
    local words = {}
    for _, field in ipairs({ 'flags1', 'flags2', 'flags3' }) do
        for name, set in pairs(d[field]) do
            if set == true and name ~= 'allow_artifact' then words[#words + 1] = name end
        end
    end
    table.sort(words)
    if d.mat_type >= 0 then
        local info = dfhack.matinfo.decode(d.mat_type, d.mat_index)
        if info then words[#words + 1] = info:toString() end
    end
    if d.item_type >= 0 then words[#words + 1] = tostring(df.item_type[d.item_type]):lower() end
    return #words > 0 and table.concat(words, ' ') or 'any item'
end

--- Citizens in a strange mood: who, which workshop they claimed, whether they
--- are at work, and what they still wait for.
function M.strange_moods()
    local out = {}
    -- The game keeps no readable start date, so remember when each was first seen.
    local path = '/opt/df-run/strange-moods.json'
    local ok, seen = pcall(M.read_json, path)
    seen = ok and type(seen) == 'table' and seen or {}
    local still = {}
    local now = df.global.cur_year * 403200 + df.global.cur_year_tick
    for _, u in ipairs(dfhack.units.getCitizens()) do
        if u.mood >= df.mood_type.Fey and u.mood <= df.mood_type.Fell then
            local row = { unit_id = u.id, name = M.unit_name(u), mood = df.mood_type[u.mood],
                          working = false, waiting_for = {} }
            local job = u.job.current_job
            if job and df.job_type[job.job_type]:match('^StrangeMood') then
                local shop = dfhack.job.getHolder(job)
                if shop then
                    row.building_id = shop.id
                    row.workshop = M.utf8(dfhack.buildings.getName(shop))
                end
                row.working = job.flags.working
                local have = {}
                for _, ref in ipairs(job.items) do
                    have[ref.job_item_idx] = (have[ref.job_item_idx] or 0) + 1
                end
                for i, d in ipairs(job.job_items.elements) do
                    -- bars and cloth are counted by size, so any one of them will do
                    local want = (d.item_type == df.item_type.BAR or d.item_type == df.item_type.CLOTH)
                        and 1 or d.quantity
                    local got = have[i] or 0
                    if got < want and not row.working then
                        -- whether the fort has it, or a caravan does, decides what to do next
                        local found, c = pcall(require('dfctl.ops.jobs')._candidates, d)
                        row.waiting_for[#row.waiting_for + 1] = { item = demand_name(d), count = want - got,
                            usable = found and c.usable or nil,
                            held = found and c.held > 0 and c.held or nil, on_caravan = found and c.trader > 0 and c.trader or nil }
                    end
                end
            end
            local key = M.world_name() .. '|' .. u.id
            -- a first sighting later than now is from a save since set aside
            still[key] = seen[key] and seen[key] <= now and seen[key] or now
            row.days = math.floor((now - still[key]) / 1200)
            out[#out + 1] = row
        end
    end
    if next(seen) or next(still) then pcall(M.write_file, path, M.json.encode(still)) end
    return out
end

return M
