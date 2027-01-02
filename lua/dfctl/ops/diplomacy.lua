-- The outpost liaison's meeting. The game waits behind a DIPLOMACY box until the
-- player opens it; diplomacy.meet_ui and diplomacy.finish_ui (bin/dfctl) press
-- the screen's buttons. The requests themselves are one priority number per
-- item, written directly, as DFHack's own "select all" button does.
local util = require('dfctl.util')
local M = {}

local function screen() return df.global.game.main_interface.diplomacy end

-- ---- item lists -------------------------------------------------------------
-- The request screen's rows are the civilization's resource lists, in order.
local function titled(s) return (s:gsub("(%a)([%w']*)", function(a, b) return a:upper() .. b end)) end

local function mat_name(t, i)
    local info = dfhack.matinfo.decode(t, i)
    return info and titled(info:toString()) or ('material %d:%d'):format(t, i)
end

local function materials(list)
    local out = {}
    for i = 0, #list.mat_index - 1 do out[#out + 1] = mat_name(list.mat_type[i], list.mat_index[i]) end
    return out
end

local function inorganics(vec)
    local out = {}
    for i = 0, #vec - 1 do out[#out + 1] = mat_name(0, vec[i]) end
    return out
end

local function defs(vec, raws)
    local out = {}
    for i = 0, #vec - 1 do
        local d = raws[vec[i]]
        out[#out + 1] = d and titled(d.name_plural) or ('type %d'):format(vec[i])
    end
    return out
end

local function creatures(races, castes)
    local out = {}
    for i = 0, #races - 1 do
        local c = df.global.world.raws.creatures.all[races[i]]
        out[#out + 1] = titled(c.caste[castes[i]].caste_name[0])
    end
    return out
end

local function growths(plants, parts)
    local out = {}
    for i = 0, #plants - 1 do
        local p = df.global.world.raws.plants.all[plants[i]]
        out[#out + 1] = titled(p.growths[parts[i]].name_plural)
    end
    return out
end

local function sources(res)
    local d = df.global.world.raws.itemdefs
    local function mat(group, key) return function() return materials(res[group][key]) end end
    local function items(key, raws) return function() return defs(res[key], d[raws]) end end
    local wood, plant, silk, wool = mat('organic', 'wood'), mat('organic', 'fiber'),
        mat('organic', 'silk'), mat('organic', 'wool')
    local leather, crafts = mat('organic', 'leather'), mat('misc_mat', 'crafts')
    return {
        Leather = leather, ClothPlant = plant, ClothSilk = silk, ClothYarn = wool,
        Crafts = crafts, CupsMugsGoblets = crafts, Wood = wood,
        MetalBars = function() return inorganics(res.metals) end,
        SmallCutGems = function() return inorganics(res.gems) end,
        LargeCutGems = function() return inorganics(res.gems) end,
        StoneBlocks = function() return inorganics(res.stones) end,
        Stone = function() return inorganics(res.stones) end,
        Seeds = function() return materials(res.seeds) end,
        Anvils = mat('metal', 'anvil'),
        Weapons = items('weapon_type', 'weapons'), TrainingWeapons = items('training_weapon_type', 'weapons'),
        Ammo = items('ammo_type', 'ammo'), TrapComponents = items('trapcomp_type', 'trapcomps'),
        DiggingImplements = items('digger_type', 'weapons'), Bodywear = items('armor_type', 'armor'),
        Headwear = items('helm_type', 'helms'), Handwear = items('gloves_type', 'gloves'),
        Footwear = items('shoes_type', 'shoes'), Legwear = items('pants_type', 'pants'),
        Shields = items('shield_type', 'shields'), Toys = items('toy_type', 'toys'),
        Instruments = items('instrument_type', 'instruments'), Tools = items('tool_type', 'tools'),
        Pets = function() return creatures(res.animals.pet_races, res.animals.pet_castes) end,
        Drinks = mat('misc_mat', 'booze'), Cheese = mat('misc_mat', 'cheese'),
        Powders = mat('misc_mat', 'powders'), Extracts = mat('misc_mat', 'extracts'),
        Meat = mat('misc_mat', 'meat'),
        Fish = function() return creatures(res.fish_races, res.fish_castes) end,
        Eggs = function() return creatures(res.egg_races, res.egg_castes) end,
        Plants = function() return materials(res.plants) end,
        FruitsNuts = function() return growths(res.tree_fruit_plants, res.tree_fruit_growths) end,
        GardenVegetables = function() return growths(res.shrub_fruit_plants, res.shrub_fruit_growths) end,
        Cages = mat('misc_mat', 'cages'),
        BagsLeather = leather, BagsPlant = plant, BagsSilk = silk, BagsYarn = wool,
        ThreadPlant = plant, ThreadSilk = silk, ThreadYarn = wool,
        RopesPlant = plant, RopesSilk = silk, RopesYarn = wool,
        Barrels = mat('misc_mat', 'barrels'), FlasksWaterskins = mat('misc_mat', 'flasks'),
        Quivers = mat('misc_mat', 'quivers'), Backpacks = mat('misc_mat', 'backpacks'),
        Sand = mat('misc_mat', 'sand'), Glass = mat('misc_mat', 'glass'), Clay = mat('misc_mat', 'clay'),
        Buckets = wood, Splints = wood, Crutches = wood,
        Miscellaneous = function()
            local w, out = res.wood_products, {}
            for i = 0, #w.item_type - 1 do
                out[#out + 1] = mat_name(w.material.mat_type[i], w.material.mat_index[i])
            end
            return out
        end,
        Parchment = mat('organic', 'parchment'),
    }
end

local function meeting()
    local list = df.global.plotinfo.dip_meeting_info
    if #list == 0 then return nil end
    return list[0]
end

-- The stored priorities, which exist only while the request page is up.
local function requests()
    local d = screen()
    if not (d.open and d.taking_requests and d.environment.dipev) then return nil end
    return d.environment.dipev.sell_requests
end

-- What can be asked for. Most are one row of the screen's category list; these
-- cover several, so that "cloth" means every kind of cloth.
local GROUPS = {
    Wood = { 'Wood' },
    Food = { 'Meat', 'Fish', 'Cheese', 'Eggs', 'Plants', 'FruitsNuts', 'GardenVegetables',
        'MeatFishRecipes', 'OtherRecipes' },
    Bars = { 'MetalBars' },
    Anvils = { 'Anvils' },  -- losing the only one stops the forges
    Picks = { 'DiggingImplements' },
    -- the game lists garments and armor together; armor level 0 is clothing.
    -- Caravans bring both in citizens' size.
    Armor = { { 'Bodywear', worn = 'armor' }, { 'Headwear', worn = 'armor' }, { 'Handwear', worn = 'armor' },
        { 'Footwear', worn = 'armor' }, { 'Legwear', worn = 'armor' }, 'Shields' },
    Clothing = { { 'Bodywear', worn = 'clothing' }, { 'Headwear', worn = 'clothing' },
        { 'Handwear', worn = 'clothing' }, { 'Footwear', worn = 'clothing' }, { 'Legwear', worn = 'clothing' } },
    Weapons = { 'Weapons', 'TrainingWeapons', 'Ammo' },
    Cloth = { 'ClothPlant', 'ClothSilk', 'ClothYarn', 'ThreadPlant', 'ThreadSilk', 'ThreadYarn' },
    Ropes = { 'RopesPlant', 'RopesSilk', 'RopesYarn' },
    Bags = { 'BagsLeather', 'BagsPlant', 'BagsSilk', 'BagsYarn' },
    CutGems = { 'SmallCutGems', 'LargeCutGems' },
    -- only what a forge or furnace can burn or coke, picked out of bigger lists
    Fuel = { 'Wood', { 'Miscellaneous', only = { coal = true, charcoal = true, coke = true } },
        { 'Stone', only = { lignite = true, ['bituminous coal'] = true } } },
}

-- where the armor level of each worn category's rows is found
local WORN = { Bodywear = { 'armor_type', 'armor' }, Headwear = { 'helm_type', 'helms' },
    Handwear = { 'gloves_type', 'gloves' }, Footwear = { 'shoes_type', 'shoes' }, Legwear = { 'pants_type', 'pants' } }

-- screen categories that are only asked for through a group
local grouped = {}
for _, parts in pairs(GROUPS) do
    for _, part in ipairs(parts) do
        if type(part) == 'string' then grouped[part] = true end
        if type(part) == 'table' and part.worn then grouped[part[1]] = true end
    end
end

local function category_names()
    local out = util.sorted_keys(GROUPS)
    for i = df.entity_sell_category._first_item, df.entity_sell_category._last_item do
        local n = df.entity_sell_category[i]
        if n and i >= 0 and not grouped[n] and not n:match('^UNUSED') then out[#out + 1] = n end
    end
    table.sort(out)
    return out
end

-- name (any case) -> the name, and the screen categories it covers
local function category(name)
    for _, known in ipairs(category_names()) do
        if known:lower() == tostring(name):lower() then
            local parts = {}
            for _, part in ipairs(GROUPS[known] or { known }) do
                local name, only, worn = part, nil, nil
                if type(part) == 'table' then name, only, worn = part[1], part.only, part.worn end
                parts[#parts + 1] = { name = name, only = only, worn = worn, index = df.entity_sell_category[name] }
            end
            return known, parts
        end
    end
    return nil, 'category must be one of: ' .. table.concat(category_names(), ', ')
end

local function names_for(cat, index)
    -- without a meeting, our own civilization's lists, for planning ahead
    local m = meeting()
    local civ = df.historical_entity.find(m and m.civ_id or df.global.plotinfo.civ_id)
    local make = sources(civ.resources)[cat]
    local names = make and make() or {}
    local r = requests()
    if r and #r.priority[index] ~= #names then
        return nil, ('%s: the screen has %d rows but %d names were found; use the browser view')
            :format(cat, #r.priority[index], #names)
    end
    return names
end

-- The rows of one screen category that a request covers: { row, name } pairs.
local function rows_of(part)
    local names, e = names_for(part.name, part.index)
    if not names then return nil, e end
    local rows, level = {}, nil
    if part.worn then
        local m = meeting()
        local civ = df.historical_entity.find(m and m.civ_id or df.global.plotinfo.civ_id)
        local list, raws = civ.resources[WORN[part.name][1]], df.global.world.raws.itemdefs[WORN[part.name][2]]
        level = function(j) return raws[list[j]].armorlevel > 0 and 'armor' or 'clothing' end
    end
    for j, name in ipairs(names) do
        if (not part.only or part.only[name:lower()]) and (not level or level(j - 1) == part.worn) then
            rows[#rows + 1] = { row = j - 1, name = name }
        end
    end
    return rows
end

-- ---- operations ---------------------------------------------------------------
M["diplomacy.status"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    -- a diplomat can be about long before there is anything to open
    local openable = screen().open or #df.global.plotinfo.dipscript_popups > 0
    local out = { meeting = openable, screen_open = screen().open,
        diplomat_arranging = (not openable and meeting() ~= nil) or nil,
        taking_requests = requests() ~= nil }
    -- the countdown is only meaningful until the screen is opened
    for _, p in ipairs(screen().open and {} or df.global.plotinfo.dipscript_popups) do
        local actor, noble = df.unit.find(p.meeting_holder_actor), df.unit.find(p.meeting_holder_noble)
        out.waiting = { visitor = actor and util.unit_name(actor), noble = noble and util.unit_name(noble),
            days_left = p.moment_time_left > 0 and p.moment_time_left // 1200 or nil }
    end
    out.choosing_land_holder = screen().open and screen().selecting_land_holder_position or nil
    local r, covered = requests(), {}
    if r then
        out.categories, out.requested = category_names(), {}
        for _, known in ipairs(out.categories) do
            local _, parts = category(known)
            local asked, total, priority = 0, 0, 0
            for _, part in ipairs(parts) do
                local rows, e = rows_of(part)
                if not rows then return nil, e end
                local vec = r.priority[part.index]
                for _, row in ipairs(rows) do
                    total = total + 1
                    if vec[row.row] > 0 then asked, priority = asked + 1, math.max(priority, vec[row.row]) end
                end
            end
            if total > 0 and asked == total then
                out.requested[#out.requested + 1] = { category = known, priority = priority, items = total }
                for _, part in ipairs(parts) do
                    for _, row in ipairs(rows_of(part)) do covered[part.index .. ':' .. row.row] = true end
                end
            end
        end
    end
    if r then
        -- marks made by hand in the browser that do not fill a category
        local other = 0
        for i = df.entity_sell_category._first_item, df.entity_sell_category._last_item do
            if i >= 0 then
                local vec = r.priority[i]
                for j = 0, #vec - 1 do
                    if vec[j] > 0 and not covered[i .. ':' .. j] then other = other + 1 end
                end
            end
        end
        out.other_items = other > 0 and other or nil
    end
    if out.choosing_land_holder then
        out.next_step = 'diplomacy.candidates, then diplomacy.elevate_ui unit_id=N'
    elseif out.waiting then out.next_step = 'diplomacy.meet_ui'
    elseif r then out.next_step = 'diplomacy.items, diplomacy.request, then diplomacy.finish_ui' end
    return out
end

local TRAITS = { 'DEPRESSION_PROPENSITY', 'CHEER_PROPENSITY', 'ALTRUISM' }
local ATTRIBUTES = { 'EMPATHY', 'SOCIAL_AWARENESS' }

-- What the screen's list and each dwarf's own pages show about who could be chosen.
M["diplomacy.candidates"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local d = screen()
    if not (d.open and d.selecting_land_holder_position) then
        return nil, 'no land holder is being chosen (diplomacy.offer_ui answer=accept first)'
    end
    local thing = require('dfctl.ops.nobles')._thing
    local rows = {}
    for i, hfid in ipairs(d.land_holder_avail_hfid) do
        local hf = df.historical_figure.find(hfid)
        local u = hf and df.unit.find(hf.unit_id)
        local soul = u and u.status.current_soul
        if soul then
            local row = { unit_id = u.id, name = util.unit_name(u), profession = dfhack.units.getProfessionName(u),
                index = i, stress = soul.personality.stress,
                in_squad = u.military.squad_id ~= -1 or nil, likes_items = {}, likes_materials = {} }
            for _, pr in ipairs(soul.preferences) do
                local kind = df.unitpref_type[pr.type]
                if kind == 'LikeItem' then
                    row.likes_items[#row.likes_items + 1] = thing(pr.item_type, pr.item_subtype, -1, -1)
                elseif kind == 'LikeMaterial' then
                    row.likes_materials[#row.likes_materials + 1] = thing(-1, -1, pr.mattype, pr.matindex)
                end
            end
            for _, t in ipairs(TRAITS) do row[t:lower()] = soul.personality.traits[t] end
            for _, a in ipairs(ATTRIBUTES) do
                row[a:lower()] = dfhack.units.getMentalAttrValue(u, df.mental_attribute_type[a])
            end
            rows[#rows + 1] = row
        end
    end
    -- civilians who want least and take things best first
    table.sort(rows, function(a, b)
        if (a.in_squad == nil) ~= (b.in_squad == nil) then return a.in_squad == nil end
        if #a.likes_items ~= #b.likes_items then return #a.likes_items < #b.likes_items end
        if a.depression_propensity ~= b.depression_propensity then
            return a.depression_propensity < b.depression_propensity
        end
        return a.stress < b.stress
    end)
    local limit, le = util.integer(args.limit or 15, 'limit', { min = 1, max = 500 })
    if not limit then return nil, le end
    local out = {}
    for i = 1, math.min(limit, #rows) do out[i] = rows[i] end
    return { count = #rows, candidates = out,
        scale = 'traits 0-100 (50 is average); stress: lower is happier; attributes about 1000 is average' }
end

-- The same as scrolling the screen's list to a candidate, before clicking them.
M["diplomacy.scroll_ui"] = function(args, ctx)
    local d = screen()
    if not (d.open and d.selecting_land_holder_position) then return nil, 'no land holder is being chosen' end
    local id, e = util.integer(args.unit_id, 'unit_id', { min = 0 })
    if not id then return nil, e end
    for i, hfid in ipairs(d.land_holder_avail_hfid) do
        local hf = df.historical_figure.find(hfid)
        if hf and hf.unit_id == id then
            local u = df.unit.find(id)
            local title = require('dfctl.ops.nobles')._noble_title(u)
            if u.military.squad_id ~= -1 then
                return nil, ('unit %d is a soldier, and nobles stay out of the military: military.unassign first, or choose another'):format(id)
            end
            d.scroll_position_land_holder_hf = i
            return { name = util.unit_name(u), title = title }
        end
    end
    return nil, ('unit %d is not on the list (see diplomacy.candidates)'):format(id)
end

M["diplomacy.items"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local cat, parts = category(args.category)
    if not cat then return nil, parts end
    local rows = {}
    for _, part in ipairs(parts) do
        local found, e = rows_of(part)
        if not found then return nil, e end
        for _, row in ipairs(found) do rows[#rows + 1] = row.name end
    end
    return { category = cat, total = #rows, items = rows }
end

M["diplomacy.request"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local r = requests()
    if not r then return nil, 'the request page is not open: diplomacy.meet_ui first' end
    local cat, parts = category(args.category)
    if not cat then return nil, parts end
    local priority, pe = 4, nil
    if args.priority ~= nil then priority, pe = util.integer(args.priority, 'priority', { min = 0, max = 4 }) end
    if not priority then return nil, pe end
    -- find every row first, so that nothing changes if a list does not match
    local picked, count = {}, 0
    for _, part in ipairs(parts) do
        local rows, e = rows_of(part)
        if not rows then return nil, e end
        picked[#picked + 1] = { index = part.index, rows = rows }
    end
    for _, part in ipairs(picked) do
        for _, row in ipairs(part.rows) do r.priority[part.index][row.row] = priority end
        count = count + #part.rows
    end
    if count == 0 then return nil, ('this civilization offers nothing in %s'):format(cat) end
    return { category = cat, priority = priority, items = count }
end

M._meta = {
    ["diplomacy.status"] = { read = true, description = "The liaison's meeting: whether one is waiting to be opened (days_left), and on the request page the categories and what is requested", params = {} },
    ["diplomacy.candidates"] = { read = true, description = "Who can be made baron while the game asks: item and material likes, stress, depression, cheer, altruism, empathy, social awareness, squad. Then diplomacy.elevate_ui", params = { "limit=15" } },
    ["diplomacy.scroll_ui"] = { read = false, description = "Scroll the candidate list to a unit (diplomacy.elevate_ui does this and then clicks them)", params = { "unit_id" } },
    ["diplomacy.items"] = { read = true, description = "What a request category covers", params = { "category" } },
    ["diplomacy.request"] = { read = false, description = "Have next year's caravan prioritize a whole category (Wood, Bars, Cloth, Clothing, ...) the fort needs, at a high markup: priority 0 (none) to 4 (default)", params = { "category", "priority" } },
}

return M
