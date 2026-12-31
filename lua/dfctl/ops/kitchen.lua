-- The Kitchen screen: which stocked ingredients may be cooked.
local util = require('dfctl.util')
local M = {}

-- Item types the Kitchen screen offers. Excluding one from cooking is DFHack's
-- kitchen exclusion, keyed by item type, subtype and material.
local INGREDIENTS = { 'PLANT', 'PLANT_GROWTH', 'SEEDS', 'DRINK', 'MEAT', 'FISH', 'CHEESE', 'EGG', 'GLOB',
    'POWDER_MISC', 'LIQUID_MISC' }

local function excluded(r)
    return dfhack.kitchen.findExclusion({ Cook = true }, r.item_type, r.subtype, r.mat_type, r.mat_index) >= 0
end

-- One row per cookable ingredient the fort has in stock, as the screen lists them.
local function stocked()
    local rows, order = {}, {}
    for _, kind in ipairs(INGREDIENTS) do
        for _, it in ipairs(df.global.world.items.other[kind] or {}) do
            local f = it.flags
            local x, y, z = dfhack.items.getPosition(it)
            if not (f.trader or f.removed or f.garbage_collect or f.rotten) and x and dfhack.maps.isTileVisible(x, y, z) then
                local mi = dfhack.matinfo.decode(it)
                if mi and mi.material.flags.EDIBLE_COOKED then
                    local r = { item_type = it:getType(), subtype = it:getSubtype(), mat_type = it:getActualMaterial(),
                        mat_index = it:getActualMaterialIndex() }
                    local key = ('%d:%d:%d:%d'):format(r.item_type, r.subtype, r.mat_type, r.mat_index)
                    if not rows[key] then
                        r.kind = kind
                        r.name = util.utf8(dfhack.items.getDescription(it, 1, false))
                        -- eaten raw or brewed it leaves a seed; cooked it does not
                        r.gives_seed = (kind == 'SEEDS' or ((kind == 'PLANT' or kind == 'PLANT_GROWTH')
                            and mi.plant and mi.plant.flags.SEED)) and true or false
                        r.stock = 0
                        rows[key], order[#order + 1] = r, r
                    end
                    rows[key].stock = rows[key].stock + it:getStackSize()
                end
            end
        end
    end
    table.sort(order, function(a, b) return a.kind < b.kind or (a.kind == b.kind and a.name < b.name) end)
    return order
end

-- Crops that would lose their seed if a cook took them.
function M._crops_at_risk()
    local out = {}
    for _, r in ipairs(stocked()) do
        if r.gives_seed and r.kind ~= 'SEEDS' and not excluded(r) then out[#out + 1] = r.name end
    end
    return out
end

M['kitchen.list'] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local out = {}
    for _, r in ipairs(stocked()) do
        out[#out + 1] = { name = r.name, type = r.kind, stock = util.approx(r.stock), cook = not excluded(r),
            gives_seed = r.gives_seed }
    end
    return { count = #out, ingredients = out }
end

local GROUPS = {
    crops = function(r) return r.gives_seed and r.kind ~= 'SEEDS' end,
    seeds = function(r) return r.kind == 'SEEDS' end,
    drinks = function(r) return r.kind == 'DRINK' end,
}

M['kitchen.set_cooking'] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local what, e = util.str(args.what, 'what', { minlen = 1, maxlen = 60 }); if not what then return nil, e end
    local cook = util.bool(args.cook, nil)
    if cook == nil then return nil, 'cook must be true or false' end
    local match = GROUPS[what:lower()]
        or function(r) return r.name:lower():find(what:lower(), 1, true) ~= nil end
    local matched, changed = 0, {}
    for _, r in ipairs(stocked()) do
        if match(r) then
            matched = matched + 1
            if excluded(r) == cook then
                local f = cook and dfhack.kitchen.removeExclusion or dfhack.kitchen.addExclusion
                if not f({ Cook = true }, r.item_type, r.subtype, r.mat_type, r.mat_index) then
                    return nil, 'the game refused to change ' .. r.name
                end
                changed[#changed + 1] = r.name
            end
        end
    end
    if matched == 0 then
        return nil, ('nothing in stock matches "%s" (use crops, seeds, drinks, or a name from kitchen.list)'):format(what)
    end
    return { what = what, cook = cook, matched = matched, changed = changed,
        note = 'covers what is in stock now: run again after new kinds of crop arrive' }
end

M._meta = {
    ['kitchen.list'] = { read = true, description = 'Cookable ingredients in stock and whether the kitchen may use each', params = {} },
    ['kitchen.set_cooking'] = { read = false, description = 'Allow or forbid cooking, as the Kitchen screen does: what=crops|seeds|drinks|NAME cook=false', params = { 'what', 'cook' } },
}

return M
