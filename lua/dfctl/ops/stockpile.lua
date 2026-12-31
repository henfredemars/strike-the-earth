-- Stockpiles: where goods are kept, which kinds each takes, their containers and
-- links between piles and workshops.
local util = require('dfctl.util')
local M = {}

-- The words callers use for categories, mapped to DFHack's preset files
-- (hack/data/stockpiles). Those files are how a pile's settings are filled in; the
-- setting structures themselves are never written by hand here.
local CATEGORY_FILES = {
    all = 'all', general = 'all',
    ammo = 'cat_ammo', animals = 'cat_animals', armor = 'cat_armor',
    bars = 'cat_bars_blocks', blocks = 'cat_bars_blocks', bars_blocks = 'cat_bars_blocks',
    cloth = 'cat_cloth', coins = 'cat_coins', corpses = 'cat_corpses',
    goods = 'cat_finished_goods', finished_goods = 'cat_finished_goods',
    food = 'cat_food', drink = 'booze', drinks = 'booze',
    furniture = 'cat_furniture', gems = 'cat_gems', leather = 'cat_leather',
    refuse = 'cat_refuse', sheets = 'cat_sheets', stone = 'cat_stone', wood = 'cat_wood',
    weapons = 'cat_weapons',
    -- "buckets" accepts bucket containers (lye buckets too), "lye" the LYE liquid
    lye = 'miscliquid',
}

-- Categories whose goods go in bins.
local BINNED = { 'ammo', 'armor', 'bars_blocks', 'cloth', 'coins', 'finished_goods', 'gems', 'leather', 'sheet', 'weapons' }

-- The narrower presets that ship with DFHack (seeds, flux, ...); cat_* are the broad ones.
local function library()
    local out = {}
    for _, f in ipairs(dfhack.filesystem.listdir(dfhack.getHackPath() .. '/data/stockpiles') or {}) do
        local name = f:match('^(.+)%.dfstock$')
        if name and not name:startswith('cat_') then out[#out + 1] = name end
    end
    table.sort(out)
    return out
end

local function preset_files(cats)
    local own = {}
    for _, name in ipairs(library()) do own[name] = name end
    local files = {}
    for _, c in ipairs(cats) do
        local key = tostring(c):lower()
        local f = CATEGORY_FILES[key] or own[key]
        if not f then
            return nil, 'unknown stockpile category: ' .. tostring(c) .. ' (see stockpile.presets)'
        end
        files[#files + 1] = f
    end
    return files
end

local function find_stockpile(id)
    local sps = df.global.world.buildings.other.STOCKPILE
    for i = 0, #sps - 1 do
        if sps[i] and sps[i].id == id then return sps[i] end
    end
    return nil
end

local function active_categories(b)
    local out = {}
    pcall(function()
        local flags = b.settings.flags
        for k, v in pairs(flags) do
            if type(v) == 'boolean' and v then out[#out + 1] = tostring(k) end
        end
    end)
    table.sort(out)
    return out
end

local function ids(vec)
    local out = {}
    for _, x in ipairs(vec) do out[#out + 1] = x.id end
    return #out > 0 and out or nil
end

local function brief(b)
    return {
        barrels = b.storage.max_barrels, bins = b.storage.max_bins, wheelbarrows = b.storage.max_wheelbarrows,
        links_only = b.stockpile_flag.use_links_only or nil,
        gives_to = ids(b.links.give_to_pile), gives_to_workshops = ids(b.links.give_to_workshop),
        takes_from = ids(b.links.take_from_pile), takes_from_workshops = ids(b.links.take_from_workshop),
        id = b.id,
        stockpile_number = b.stockpile_number,
        name = (b.name and b.name ~= '') and b.name or nil,
        pos = { x = b.x1, y = b.y1, z = b.z },
        width = b.x2 - b.x1 + 1,
        height = b.y2 - b.y1 + 1,
        categories = active_categories(b),
    }
end

-- Paint a stockpile, then fill its settings from the preset files. A preset that
-- fails to load removes the new pile, so no half-configured one is left.
M["stockpile.create"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local okp, errp = util.pos(args)
    if not okp then return nil, errp end
    local width, e = util.integer(args.width, 'width', { min = 1, max = 60 })
    if not width then return nil, e end
    local height; height, e = util.integer(args.height, 'height', { min = 1, max = 60 })
    if not height then return nil, e end
    if width * height > 500 then return nil, 'stockpile too large (limit 500 tiles)' end
    local okrect, rerr = util.require_rect(okp, width, height, 'stockpile')
    if not okrect then return nil, rerr end
    local cats = args.categories or args.presets or {}
    if type(cats) == 'string' then cats = { cats } end
    if type(cats) ~= 'table' then return nil, 'categories must be an array' end
    local files, fe = preset_files(cats)
    if not files then return nil, fe end
    -- A stockpile is an "abstract" building: a shape with no materials or construction.
    local extents = util.make_extents(width, height)
    local fields = {
        room = { x = okp.x, y = okp.y, width = width, height = height, extents = extents },
    }
    if args.name then fields.name = tostring(args.name) end
    local okb, bld, berr = pcall(dfhack.buildings.constructBuilding, {
        type = df.building_type.Stockpile, abstract = true,
        pos = okp, width = width, height = height, fields = fields,
    })
    if not okb then return nil, 'construct stockpile failed: ' .. tostring(bld) end
    if not bld then return nil, 'cannot place stockpile: ' .. tostring(berr) end

    local stockpiles = require('plugins.stockpiles')
    local applied = {}
    for _, f in ipairs(files) do
        local ok, ierr = pcall(stockpiles.import_settings, 'library/' .. f, { id = bld.id, mode = 'enable' })
        if not ok then
            pcall(dfhack.buildings.deconstruct, bld)
            return nil, ('stockpile preset %s failed: %s'):format(f, tostring(ierr))
        end
        applied[#applied + 1] = f
    end
    if #files == 0 then
        ctx.warn('no categories enabled; stockpile has no accepted items')
    end
    local found = find_stockpile(bld.id)
    if not found then return nil, 'stockpile was not found after creation' end
    -- as a pile painted in the game would: a container for every tile
    local flags = found.settings.flags
    if flags.food then found.storage.max_barrels = width * height end
    for _, flag in ipairs(BINNED) do
        if flags[flag] then found.storage.max_bins = width * height end
    end
    local out = brief(found)
    out.categories = applied
    out.revealed = util.auto_reveal(args, {
        x = math.floor((okp.x + okp.x + width - 1) / 2),
        y = math.floor((okp.y + okp.y + height - 1) / 2),
        z = okp.z,
    })
    return out
end

M["stockpile.list"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local out = {}
    local sps = df.global.world.buildings.other.STOCKPILE
    for i = 0, #sps - 1 do
        if sps[i] then out[#out + 1] = brief(sps[i]) end
    end
    table.sort(out, function(a, b) return a.id < b.id end)
    return { count = #out, stockpiles = out }
end

M["stockpile.remove"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local id, e = util.integer(args.id, 'id', { min = 0 })
    if not id then return nil, e end
    local b = find_stockpile(id)
    if not b then return nil, 'no stockpile with id ' .. id end
    local ok, res = pcall(dfhack.buildings.deconstruct, b)
    if not ok then return nil, 'remove failed: ' .. tostring(res) end
    local still = find_stockpile(id)
    return { id = id, removed = still == nil }
end

-- mode=set replaces everything: the first preset clears and the rest add to it.
M["stockpile.set_categories"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local id, e = util.integer(args.id, 'id', { min = 0 }); if not id then return nil, e end
    local b = find_stockpile(id)
    if not b then return nil, 'no stockpile with id ' .. id end
    local cats = args.categories or args.presets
    if type(cats) == 'string' then cats = { cats } end
    if type(cats) ~= 'table' or #cats == 0 then return nil, 'categories must be a non-empty array' end
    local mode = tostring(args.mode or 'enable'):lower()
    if mode ~= 'enable' and mode ~= 'disable' and mode ~= 'set' then
        return nil, 'mode must be enable, disable, or set'
    end
    local files, fe = preset_files(cats)
    if not files then return nil, fe end
    local before = active_categories(b)
    local stockpiles = require('plugins.stockpiles')
    local applied = {}
    if mode == 'disable' then
        for _, f in ipairs(files) do
            if f == 'all' or f == 'everything' then
                return nil, 'name what to disable, or use mode=set with what to keep'
            end
        end
    end
    for i, f in ipairs(files) do
        local apply_mode = mode
        if mode == 'set' and i > 1 then apply_mode = 'enable' end
        local ok, ierr = true, nil
        local whole = mode == 'disable' and f:match('^cat_(.+)$')
        if whole then
            -- importing with mode=disable empties a category but leaves it switched on
            b.settings.flags[whole == 'sheets' and 'sheet' or whole] = false
        else
            ok, ierr = pcall(stockpiles.import_settings, 'library/' .. f, { id = b.id, mode = apply_mode })
        end
        if not ok then
            return nil, ('stockpile preset %s failed (%s): %s'):format(f, apply_mode, tostring(ierr))
        end
        applied[#applied + 1] = f
    end
    local found = find_stockpile(id)
    return {
        id = id, mode = mode, applied = applied,
        categories_before = before,
        categories_after = found and active_categories(found) or nil,
    }
end

M["stockpile.contents"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local id, e = util.integer(args.id, 'id', { min = 0 })
    if not id then return nil, e end
    local b = find_stockpile(id)
    if not b then return nil, 'no stockpile with id ' .. id end
    local ok, items = pcall(dfhack.buildings.getStockpileContents, b)
    if not ok then return nil, 'cannot read stockpile contents: ' .. tostring(items) end
    local out = {}
    for _, item in ipairs(items or {}) do
        local desc = nil
        pcall(function() desc = dfhack.items.getReadableDescription(item) end)
        out[#out + 1] = {
            id = item.id,
            type = (function() local o, n = pcall(function() return df.item_type[item:getType()] end); return o and n or nil end)(),
            description = desc and util.utf8(tostring(desc):gsub('[%z\1-\31\127-\255]', '')) or nil,
            stack_size = (function() local o, v = pcall(function() return item.stack_size end); return o and v or nil end)(),
        }
    end
    return { id = id, name = (b.name and b.name ~= '') and b.name or nil, count = #out, items = out }
end

M["stockpile.presets"] = function(args, ctx)
    local broad = {}
    for name in pairs(CATEGORY_FILES) do broad[#broad + 1] = name end
    table.sort(broad)
    return { broad = broad, narrow = library() }
end

M["stockpile.configure"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local id, e = util.integer(args.id, 'id', { min = 0 }); if not id then return nil, e end
    local b = find_stockpile(id)
    if not b then return nil, 'no stockpile with id ' .. id end
    local tiles = (b.x2 - b.x1 + 1) * (b.y2 - b.y1 + 1)
    local set = {}
    for _, key in ipairs({ 'barrels', 'bins', 'wheelbarrows' }) do
        if args[key] ~= nil then
            local n; n, e = util.integer(args[key], key, { min = 0, max = tiles })
            if not n then return nil, e end
            set['max_' .. key] = n
        end
    end
    local only, be = util.bool_arg(args.links_only, 'links_only', nil)
    if be then return nil, be end
    if not next(set) and only == nil and args.name == nil then
        return nil, 'give at least one of barrels, bins, wheelbarrows, links_only, name'
    end
    for field, n in pairs(set) do b.storage[field] = n end
    if only ~= nil then b.stockpile_flag.use_links_only = only end
    if args.name ~= nil then b.name = tostring(args.name) end
    return brief(b)
end

-- One end of a link: a stockpile, or a workshop or furnace. Each keeps the
-- link in its own list, which the game expects to match.
local function link_end(id)
    local b = df.building.find(id)
    if df.building_stockpilest:is_instance(b) then return b, b.links, true end
    if df.building_workshopst:is_instance(b) or df.building_furnacest:is_instance(b) then
        return b, b.profile.links, false
    end
    return nil, nil, nil
end

-- Add a building to a link list, or take it out; true when the list changed.
local function set_member(vec, x, present)
    for i = #vec - 1, 0, -1 do
        if vec[i].id == x.id then
            if present then return false end
            vec:erase(i)
            return true
        end
    end
    if not present then return false end
    vec:insert('#', x)
    return true
end

-- A link is recorded at both ends: the giver's "gives to" and the taker's "takes
-- from". Piles keep separate lists for linked piles and linked workshops.
M["stockpile.link"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local from, e = util.integer(args.from, 'from', { min = 0 }); if not from then return nil, e end
    local to; to, e = util.integer(args.to, 'to', { min = 0 }); if not to then return nil, e end
    local remove, be = util.bool_arg(args.remove, 'remove', false)
    if be then return nil, be end
    local a, al, a_pile = link_end(from)
    local b, bl, b_pile = link_end(to)
    if not a or not b then return nil, 'from= and to= are ids of stockpiles, workshops or furnaces' end
    if from == to or not (a_pile or b_pile) then return nil, 'a link joins a stockpile to another pile or a workshop' end
    local changed = set_member(b_pile and al.give_to_pile or al.give_to_workshop, b, not remove)
    set_member(a_pile and bl.take_from_pile or bl.take_from_workshop, a, not remove)
    return { from = from, to = to, linked = not remove, changed = changed }
end

M._meta = {
    ["stockpile.presets"] = { read = true, description = "Names stockpiles accept as categories: broad ones, and narrow ones such as seeds, booze, flux or ironbars" },
    ["stockpile.configure"] = { read = false, description = "Set a stockpile's barrels, bins, wheelbarrows, name or links_only", params = { "id", "barrels", "bins", "wheelbarrows", "links_only", "name" } },
    ["stockpile.link"] = { read = false, description = "Feed one stockpile or workshop from another (from= gives to to=); remove=true unlinks", params = { "from", "to", "remove" } },
    ["stockpile.create"] = { read = false, description = "Create a stockpile rectangle with category presets", params = { "x", "y", "z", "width", "height", "categories", "name", "presets" } },
    ["stockpile.list"] = { read = true, description = "List stockpiles including active category flags" },
    ["stockpile.set_categories"] = { read = false, description = "Change stockpile categories using preset files: mode=enable (add), disable (remove), or set (clear and replace)", params = { "id", "categories", "mode=enable", "presets" } },
    ["stockpile.remove"] = { read = false, description = "Remove a stockpile by id", params = { "id" } },
    ["stockpile.contents"] = { read = true, description = "List items currently in a stockpile", params = { "id" } },
}

return M
