local util = require('dfctl.util')
local M = {}

local CATEGORY_FLAGS = {
    ammo = 'ammo', animals = 'animals', armor = 'armor',
    bars = 'bars_blocks', blocks = 'bars_blocks', bars_blocks = 'bars_blocks',
    cloth = 'cloth', coins = 'coins', corpses = 'corpses',
    goods = 'finished_goods', finished_goods = 'finished_goods',
    food = 'food', drink = 'food', drinks = 'food', seeds = 'food', meat = 'food', plants = 'food',
    furniture = 'furniture', gems = 'gems', leather = 'leather',
    refuse = 'refuse', sheets = 'sheet', stone = 'stone', wood = 'wood',
    weapons = 'weapons',
}

local CATEGORY_FILES = {
    all = 'all', general = 'all',
    ammo = 'cat_ammo', animals = 'cat_animals', armor = 'cat_armor',
    bars = 'cat_bars_blocks', blocks = 'cat_bars_blocks', bars_blocks = 'cat_bars_blocks',
    cloth = 'cat_cloth', coins = 'cat_coins', corpses = 'cat_corpses',
    goods = 'cat_finished_goods', finished_goods = 'cat_finished_goods',
    food = 'cat_food', drink = 'cat_food', drinks = 'cat_food', seeds = 'cat_food', meat = 'cat_food', plants = 'cat_food',
    furniture = 'cat_furniture', gems = 'cat_gems', leather = 'cat_leather',
    refuse = 'cat_refuse', sheets = 'cat_sheets', stone = 'cat_stone', wood = 'cat_wood',
    weapons = 'cat_weapons',
    -- DFHack stockpile preset files for targeted stockpiles.  "buckets" accepts
    -- bucket containers (including lye buckets); "lye" accepts the LYE liquid.
    buckets = 'buckets', lye = 'miscliquid',
}

local function make_extents(width, height)
    local area = width * height
    local extents = df.reinterpret_cast(df.building_extents_type, df.new('uint8_t', area))
    for i = 0, area - 1 do extents[i] = 1 end
    return extents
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

local function brief(b)
    return {
        id = b.id,
        stockpile_number = b.stockpile_number,
        name = (b.name and b.name ~= '') and b.name or nil,
        pos = { x = b.x1, y = b.y1, z = b.z },
        width = b.x2 - b.x1 + 1,
        height = b.y2 - b.y1 + 1,
        categories = active_categories(b),
    }
end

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
    local files = {}
    for _, c in ipairs(cats) do
        local f = CATEGORY_FILES[tostring(c):lower()]
        if not f then
            return nil, 'unknown stockpile category: ' .. tostring(c) .. '; choices: ' .. table.concat(util.sorted_keys(CATEGORY_FILES), ', ')
        end
        files[#files + 1] = f
    end
    local extents = make_extents(width, height)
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
    local files = {}
    for _, c in ipairs(cats) do
        local f = CATEGORY_FILES[tostring(c):lower()]
        if not f then
            return nil, 'unknown stockpile category: ' .. tostring(c) .. '; choices: ' .. table.concat(util.sorted_keys(CATEGORY_FILES), ', ')
        end
        files[#files + 1] = f
    end
    local before = active_categories(b)
    local stockpiles = require('plugins.stockpiles')
    local applied = {}
    if mode == 'disable' then
        for _, c in ipairs(cats) do
            local flag = CATEGORY_FLAGS[tostring(c):lower()]
            if not flag then
                return nil, ('category %q has no single disable flag; use mode=set with enable categories'):format(tostring(c))
            end
            local okf2, err2 = pcall(function() b.settings.flags[flag] = false end)
            if not okf2 then return nil, 'failed to disable category ' .. tostring(c) .. ': ' .. tostring(err2) end
            applied[#applied + 1] = flag
        end
    else
        for i, f in ipairs(files) do
            local apply_mode = mode
            if mode == 'set' then apply_mode = (i == 1) and 'set' or 'enable' end
            local ok, ierr = pcall(stockpiles.import_settings, 'library/' .. f, { id = b.id, mode = apply_mode })
            if not ok then
                return nil, ('stockpile preset %s failed (%s): %s'):format(f, apply_mode, tostring(ierr))
            end
            applied[#applied + 1] = f
        end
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

M._meta = {
    ["stockpile.create"] = { read = false, description = "Create a stockpile rectangle with category presets", params = { "x", "y", "z", "width", "height", "categories", "name" } },
    ["stockpile.list"] = { read = true, description = "List stockpiles including active category flags" },
    ["stockpile.set_categories"] = { read = false, description = "Change stockpile categories using preset files: mode=enable (add), disable (remove), or set (clear and replace)", params = { "id", "categories", "mode=enable" } },
    ["stockpile.remove"] = { read = false, description = "Remove a stockpile by id", params = { "id" } },
    ["stockpile.contents"] = { read = true, description = "List items currently in a stockpile", params = { "id" } },
}

return M
