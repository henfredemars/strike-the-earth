-- Finding and flagging items. Only items on tiles the player has seen are shown.
local util = require('dfctl.util')
local M = {}

local CATEGORY_TYPES = {
    drink = { DRINK = true },
    food = { FOOD = true, MEAT = true, FISH_RAW = true, FISH = true, PLANT = true, CHEESE = true, EGG = true, MILL = true },
    seeds = { SEEDS = true },
    wood = { WOOD = true },
    stone = { BOULDER = true },
    bars = { BAR = true, BLOCKS = true },
    cloth = { CLOTH = true },
    leather = { SKIN = true },
    gems = { ROUGH = true, SMALLGEM = true, GEM = true },
    weapons = { WEAPON = true, AMMO = true, TRAPCOMP = true },
    armor = { ARMOR = true, HELM = true, GLOVES = true, SHOES = true, PANTS = true, SHIELD = true },
    furniture = { BED = true, TABLE = true, CHAIR = true, CABINET = true, BOX = true, COFFIN = true, STATUE = true, WEAPONRACK = true, ARMORSTAND = true, DOOR = true, HATCH = true, FLOODGATE = true, CAGE = true, QUIVER = true, BACKPACK = true },
    containers = { BARREL = true, BIN = true, BAG = true, BUCKET = true, CAGE = true, BACKPACK = true, QUIVER = true, FLASK = true },
    finished_goods = { RING = true, AMULET = true, CROWN = true, BRACELET = true, EARRING = true, FIGURINE = true, TOY = true, INSTRUMENT = true, BOOK = true, GOBLET = true, SCEPTER = true },
}

local function category_of(t, item)
    if t == 'TOOL' and item and util.is_food_container(item) then return 'containers' end
    for cat, set in pairs(CATEGORY_TYPES) do
        if set[t] then return cat end
    end
    return 'other'
end

local function item_pos(item)
    local ok, x, y, z = pcall(dfhack.items.getPosition, item)
    if ok and x ~= nil then return { x = x, y = y, z = z } end
    return nil
end

-- Items only "exist" for the player once their map tile has been revealed.
-- Never leak cave/off-map items (and their counts) before discovery.
local function is_revealed(item)
    local pos = item_pos(item)
    if not pos then return false end
    local ok, flags = pcall(dfhack.maps.getTileFlags, pos.x, pos.y, pos.z)
    return ok and flags ~= nil and not flags.hidden
end

local function clean_desc(item)
    local ok, d = pcall(dfhack.items.getReadableDescription, item)
    if not ok or type(d) ~= 'string' then return nil end
    d = d:gsub('[%z\1-\31\127-\255]', '')
    return util.utf8(d)
end

local function true_flags(item)
    local out = {}
    for k, v in pairs(item.flags) do
        if type(v) == 'boolean' and v then out[#out + 1] = k end
    end
    table.sort(out)
    return out
end

local function sfield(obj, key)
    local ok, v = pcall(function() return obj[key] end)
    if ok then return v end
    return nil
end

local function container_type(t)
    return (CATEGORY_TYPES.containers[t] == true)
end

local function contained_items(item)
    local ok, items = pcall(dfhack.items.getContainedItems, item)
    if ok and type(items) == 'table' then return items end
    return {}
end

local function item_brief(item, include_flags)
    local t = util.type_name(item)
    local out = {
        id = item.id,
        type = t,
        category = category_of(t, item),
        subtype = (function() local ok, v = pcall(function() return item:getSubtype() end); return ok and v or nil end)(),
        mat_type = sfield(item, 'mat_type'),
        mat_index = sfield(item, 'mat_index'),
        quality = sfield(item, 'quality'),
        stack_size = sfield(item, 'stack_size'),
        pos = item_pos(item),
        description = clean_desc(item),
        trader = util.is_trader_item(item),
    }
    if container_type(t) or util.is_food_container(item) then
        local n = #contained_items(item)
        out.container = true
        out.contained_count = n
        out.empty = (n == 0)
    end
    if include_flags then
        out.flags = true_flags(item)
    else
        out.forbidden = item.flags.forbid and true or false
        out.dumped = item.flags.dump and true or false
        out.on_ground = item.flags.on_ground and true or false
        out.in_job = item.flags.in_job and true or false
        out.artifact = item.flags.artifact and true or false
        out.in_building = item.flags.in_building and true or false
    end
    return out
end

local function iterate_items(source)
    local out = {}
    if source == 'in_play' then
        local vec = df.global.world.items.other.IN_PLAY
        for i = 0, #vec - 1 do if vec[i] then out[#out + 1] = vec[i] end end
    else
        local vec = df.global.world.items.all
        for i = 0, #vec - 1 do if vec[i] then out[#out + 1] = vec[i] end end
    end
    return out
end

M._is_revealed = is_revealed

M["items.stocks"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local cats, types = {}, {}
    local total = 0
    for _, item in ipairs(iterate_items('all')) do
        if is_revealed(item) then
            local t = util.type_name(item)
            local c = category_of(t, item)
            cats[c] = (cats[c] or 0) + 1
            types[t] = (types[t] or 0) + 1
            total = total + 1
        end
    end
    for k, v in pairs(cats) do cats[k] = util.approx(v) end
    for k, v in pairs(types) do types[k] = util.approx(v) end
    return { total_items = util.approx(total), categories = cats, types = types,
        approximate = util.rounded_why() and true or nil, rounded_because = util.rounded_why() }
end

-- What steel is made from, as the stocks screen would show it.
M["items.steel"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local n = { iron_bars = 0, pig_iron_bars = 0, steel_bars = 0, fuel_bars = 0,
        flux_boulders = 0, iron_ore_boulders = 0, coal_boulders = 0 }
    local iron = dfhack.matinfo.find('IRON').index
    local function add(key, item) n[key] = n[key] + item:getStackSize() end
    for _, item in ipairs(iterate_items('all')) do
        local t = util.type_name(item)
        if (t == 'BAR' or t == 'BOULDER') and is_revealed(item) and not util.is_trader_item(item)
                and not item.flags.forbid and not item.flags.construction and not item.flags.in_building then
            local info = dfhack.matinfo.decode(item)
            local ore = info and info.inorganic
            if t == 'BAR' then
                if info and info.material.state_name.Solid == 'coke' or info and info.material.state_name.Solid == 'charcoal' then add('fuel_bars', item)
                elseif ore and ore.id == 'IRON' then add('iron_bars', item)
                elseif ore and ore.id == 'PIG_IRON' then add('pig_iron_bars', item)
                elseif ore and ore.id == 'STEEL' then add('steel_bars', item) end
            elseif ore then
                for _, c in ipairs(info.material.reaction_class) do
                    if c.value == 'FLUX' then add('flux_boulders', item) end
                end
                for _, m in ipairs(ore.metal_ore.mat_index) do
                    if m == iron then add('iron_ore_boulders', item) end
                end
                if ore.id == 'COAL_BITUMINOUS' or ore.id == 'LIGNITE' then add('coal_boulders', item) end
            end
        end
    end
    local short = {}
    if n.iron_bars == 0 then short[#short + 1] = n.iron_ore_boulders > 0 and 'iron bars: smelt the ore' or 'iron ore: dig or buy it' end
    if n.flux_boulders == 0 then short[#short + 1] = 'flux stone: dig it, or order it as stone (not blocks) from the liaison' end
    if n.fuel_bars == 0 then short[#short + 1] = n.coal_boulders > 0 and 'fuel: make coke' or 'fuel: make charcoal' end
    if n.pig_iron_bars == 0 then short[#short + 1] = 'pig iron (needed for steel): smelt it from an iron bar, flux and fuel' end
    n.short = short
    return n
end

-- Every item passing all the given filters. `limit` cuts the rows returned, not
-- the items searched.
M["items.list"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local source = args.source or 'all'
    if source ~= 'all' and source ~= 'in_play' then
        return nil, 'source must be "all" or "in_play"'
    end
    local limit, le = util.integer(args.limit or 100, 'limit', { min = 1, max = 100000 })
    if not limit then return nil, le end
    local out = {}
    local cat_filter = args.category and tostring(args.category):lower() or nil
    if cat_filter and cat_filter ~= 'other' and not CATEGORY_TYPES[cat_filter] then
        return nil, 'unknown item category: ' .. cat_filter .. ' (choices: other, ' .. table.concat(util.sorted_keys(CATEGORY_TYPES), ', ') .. ')'
    end
    local type_filter = args.type and tostring(args.type):upper() or nil
    if type_filter and df.item_type[type_filter] == nil then
        local like = { SOAP = 'BAR', CHARCOAL = 'BAR', COKE = 'BAR', ASH = 'BAR', MEAL = 'FOOD', CHEST = 'BOX',
            COFFER = 'BOX', MECHANISM = 'TRAPPARTS', MECHANISMS = 'TRAPPARTS', LOG = 'WOOD', THRONE = 'CHAIR',
            MUG = 'GOBLET', POT = 'TOOL', BOOTS = 'SHOES', BARS = 'BAR', SEED = 'SEEDS', BOULDERS = 'BOULDER' }
        local hint = like[type_filter] and ('did you mean type=' .. like[type_filter] .. '? ') or ''
        return nil, ("unknown item type: %s (%sor search by name: where='description~%s')"):format(
            type_filter, hint, type_filter:lower())
    end
    local function opt_bool(field)
        if args[field] == nil then return nil end
        local b, e = util.bool_arg(args[field], field, nil)
        if b == nil then return nil, e end
        return b
    end
    local only_forbid, fe = opt_bool('forbid'); if fe then return nil, fe end
    local only_empty, ee = opt_bool('empty'); if ee then return nil, ee end
    local only_in_job, ie = opt_bool('in_job'); if ie then return nil, ie end
    local raw_owned = args.owned_only
    if raw_owned == nil then raw_owned = args.exclude_trader end
    local owned_only, oe = util.bool_arg(raw_owned, 'owned_only/exclude_trader', false)
    if owned_only == nil then return nil, oe end
    local name_filter = args.name and tostring(args.name):lower() or nil
    if args.flag ~= nil and type(args.flag) ~= 'string' then
        return nil, 'flag must be a string item flag name'
    end
    local flag_filter = args.flag and tostring(args.flag) or nil
    local trader_excluded = 0
    for _, item in ipairs(iterate_items(source)) do
        local t = util.type_name(item)
        local keep = true
        if owned_only and util.is_trader_item(item) then keep = false; trader_excluded = trader_excluded + 1 end
        if keep and type_filter and t ~= type_filter then keep = false end
        if keep and cat_filter and category_of(t, item) ~= cat_filter then keep = false end
        if keep and only_forbid ~= nil and (item.flags.forbid and true or false) ~= only_forbid then keep = false end
        if keep and only_in_job ~= nil and (item.flags.in_job and true or false) ~= only_in_job then keep = false end
        if keep and only_empty ~= nil then
            if not (container_type(t) or util.is_food_container(item)) then
                keep = false
            else
                local empty = (#contained_items(item) == 0)
                if empty ~= only_empty then keep = false end
            end
        end
        if keep and name_filter then
            local d = clean_desc(item)
            if not d or not d:lower():find(name_filter, 1, true) then keep = false end
        end
        if keep and flag_filter then
            local on = false
            pcall(function() on = item.flags[flag_filter] == true end)
            if not on then keep = false end
        end
        if keep and not is_revealed(item) then keep = false end
        if keep then out[#out + 1] = item_brief(item, false) end
    end
    table.sort(out, function(a, b) return a.id < b.id end)
    local total = #out
    if total > limit then for i = total, limit + 1, -1 do out[i] = nil end end
    return {
        count = util.approx(total), returned = #out, items = out,
        approximate = util.rounded_why() and true or nil, rounded_because = util.rounded_why(),
        owned_only = owned_only, trader_excluded = trader_excluded,
    }
end

M["items.detail"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local id, e = util.integer(args.id, 'id', { min = 0 }); if not id then return nil, e end
    local item = df.item.find(id)
    if not item then return nil, 'no item with id ' .. id end
    local out = item_brief(item, true)
    pcall(function() out.value = dfhack.items.getValue(item) end)
    pcall(function() out.age = item.age end)   -- counts in steps of 10 ticks
    pcall(function() out.meltable = dfhack.items.canMelt(item) end)
    if out.container then
        out.contained_items = {}
        for _, child in ipairs(contained_items(item)) do
            local ct = util.type_name(child)
            out.contained_items[#out.contained_items + 1] = {
                id = child.id,
                type = ct,
                description = clean_desc(child),
                stack_size = sfield(child, 'stack_size'),
            }
        end
    end
    return out
end

local FLAG_MAP = { forbid = 'forbid', dump = 'dump', melt = 'melt', hidden = 'hidden' }

M["items.set_flag"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local flag = FLAG_MAP[tostring(args.flag or '')]
    if not flag then return nil, 'flag must be one of: forbid, dump, melt, hidden' end
    local enable, ee = util.bool_arg(args.enabled, 'enabled', true)
    if enable == nil then return nil, ee end
    if (args.id == nil) == (args.ids == nil) then return nil, 'give exactly one of id or ids' end
    local ids = args.ids
    if args.id ~= nil then
        local id, ide = util.integer(args.id, 'id', { min = 0 })
        if not id then return nil, ide end
        if not df.item.find(id) then return nil, 'no item with id ' .. id end
        local item = df.item.find(id)
        local before = item.flags[flag] and true or false
        item.flags[flag] = enable
        return { id = id, type = util.type_name(item), flag = flag, before = before, after = item.flags[flag] and true or false }
    end
    if type(ids) ~= 'table' then return nil, 'ids must be an array' end
    if #ids == 0 then return nil, 'ids must not be empty' end
    local changed, missing = 0, {}
    for i, raw in ipairs(ids) do
        local id, ide = util.integer(raw, ('ids[%d]'):format(i), { min = 0 })
        if not id then return nil, ide end
        local item = df.item.find(id)
        if item then
            if (item.flags[flag] and true or false) ~= enable then
                item.flags[flag] = enable
                changed = changed + 1
            end
        else
            missing[#missing + 1] = raw
        end
    end
    return { flag = flag, enabled = enable, requested = #ids, changed = changed, missing = missing }
end

M._meta = {
    ["items.stocks"] = { read = true, description = "Stock counts by category and item type" },
    ["items.steel"] = { read = true, description = "Steel inputs in stock (iron, pig iron, flux, fuel, ore, coal) and what is missing" },
    ["items.list"] = { read = true, description = "List/search items (items on unrevealed map tiles are silently omitted, so cave items stay hidden until discovered); container fields include empty/contained_count; filters include name substring, empty, flag, forbid, in_job, owned_only/exclude_trader (exclude trader-flagged caravan leftovers); type is exact DF item type (unknown types error)", params = { "category", "type", "forbid", "in_job", "empty", "name", "flag", "owned_only", "exclude_trader", "source=all|in_play", "limit" } },
    ["items.detail"] = { read = true, description = "Item detail, flags, and contained items for containers", params = { "id" } },
    ["items.set_flag"] = { read = false, description = "Set forbid/dump/melt/hidden on one item (id) or several (ids)", params = { "id", "ids", "flag", "enabled" } },
}

return M
