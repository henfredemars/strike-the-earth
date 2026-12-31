-- The fort's dead who are not yet laid to rest, and memorial slabs for them.
--
-- A dwarf rests once a part of the body lies in a coffin, or a slab engraved
-- with their name has been built. Until then they may rise as a ghost.
local util = require('dfctl.util')

local M = {}

-- Dead members of our civilization and race. Passing merchants and visitors
-- can share both, and are not the fort's to bury.
local function our_dead()
    local out = {}
    for _, u in ipairs(df.global.world.units.all) do
        if u.civ_id == df.global.plotinfo.civ_id and u.race == df.global.plotinfo.race_id
                and u.hist_figure_id >= 0 and (dfhack.units.isDead(u) or dfhack.units.isGhost(u))
                and not (u.flags1.merchant or u.flags1.diplomat or u.flags2.visitor) then
            out[#out + 1] = u
        end
    end
    return out
end

-- Unit ids with remains in a coffin, and historical figures with a slab standing.
local function honoured()
    local buried, engraved = {}, {}
    for _, coffin in ipairs(df.global.world.buildings.other.COFFIN) do
        for _, held in ipairs(coffin.contained_items) do
            local item = held.item
            if df.item_corpsest:is_instance(item) or df.item_corpsepiecest:is_instance(item) then
                buried[item.unit_id] = true
            end
        end
    end
    for _, slab in ipairs(df.global.world.items.other.SLAB) do
        if slab.flags.in_building and slab.engraving_type == df.slab_engraving_type.Memorial then
            engraved[slab.topic] = true
        end
    end
    return buried, engraved
end

function M._unhonoured()
    local buried, engraved = honoured()
    local out = {}
    for _, u in ipairs(our_dead()) do
        local ghost = dfhack.units.isGhost(u)
        if ghost or not (buried[u.id] or engraved[u.hist_figure_id]) then
            out[#out + 1] = { unit_id = u.id, name = util.unit_name(u), ghost = ghost or nil }
        end
    end
    return out
end

M["memorial.list"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    return { unhonoured = M._unhonoured(),
        note = 'bury: a Tomb zone with one coffin, not overlapping another tomb. Or memorial.engrave unit_id=N, then build the slab' }
end

M["memorial.engrave"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local id, e = util.integer(args.unit_id, 'unit_id', { min = 0 })
    if not id then return nil, e end
    local u = df.unit.find(id)
    if not u or not (dfhack.units.isDead(u) or dfhack.units.isGhost(u)) then
        return nil, ('unit %d is not dead'):format(id)
    end
    if u.hist_figure_id < 0 then return nil, ('unit %d has no history to engrave'):format(id) end
    local blank = false
    for _, slab in ipairs(df.global.world.items.other.SLAB) do
        blank = blank or (slab.engraving_type == df.slab_engraving_type.Slab and not slab.flags.in_building)
    end
    if not blank then
        ctx.warn('there is no blank slab yet: workshop.add_job at a Masons, job="construct slab"')
    end
    -- engraving is an ordinary manager order that carries the historical figure
    local made, err = require('dfctl.ops.jobs')['workorder.add']({ order = { job = 'EngraveSlab',
        hist_figure = u.hist_figure_id } }, ctx)
    if not made then return nil, err end
    if not dfhack.units.getUnitByNobleRole('manager') then
        ctx.warn('there is no manager, so the order will not run: nobles.assign position=MANAGER unit_id=UNIT')
    end
    return { unit_id = id, name = util.unit_name(u), order_id = made.created.id,
        next = 'once engraved (needs a Craftsdwarfs workshop), build.furniture type=Slab to put it up' }
end

M._meta = {
    ["memorial.list"] = { read = true, description = "The fort's dead who are neither buried nor memorialised, ghosts marked", params = {} },
    ["memorial.engrave"] = { read = false, description = "Order a slab engraved for a dead dwarf (needs a blank slab, a manager and a Craftsdwarfs); build the engraved slab afterwards", params = { "unit_id" } },
}

return M
