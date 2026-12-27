-- Things a player would notice and deal with that are easy to miss through dfctl.
local util = require('dfctl.util')
local M = {}

local REQUESTS = { rq_diagnosis = 'diagnosis', rq_immobilize = 'immobilizing', rq_dressing = 'dressing',
    rq_cleaning = 'cleaning', rq_surgery = 'surgery', rq_suture = 'stitches', rq_setting = 'bone setting',
    rq_traction = 'traction', rq_crutch = 'a crutch' }

local function hurt(u)
    local needs = {}
    if u.health then
        for flag, label in pairs(REQUESTS) do
            if u.health.flags[flag] then needs[#needs + 1] = label end
        end
        if #needs == 0 and u.health.flags.needs_healthcare then needs[1] = 'healthcare' end
    end
    table.sort(needs)
    local bleeding, pain = false, false
    for _, w in ipairs(u.body.wounds) do
        if w.syndrome_id == -1 then   -- drink and other syndromes also count as "wounds"
            for _, p in ipairs(w.parts) do
                bleeding = bleeding or p.bleeding > 0
                pain = pain or p.pain > 0
            end
        end
    end
    if #needs > 0 or bleeding or pain then
        return { id = u.id, name = util.unit_brief(u).name, needs = needs,
            bleeding = bleeding or nil, in_pain = pain or nil }
    end
end

local GEAR = { { 'weapon', 'WEAPON' }, { 'body armour', 'ARMOR' }, { 'helmet', 'HELM' }, { 'shield', 'SHIELD' } }

local function unarmed(u)
    local worn = {}
    for _, inv in ipairs(u.inventory) do
        local mode = df.inv_item_role_type[inv.mode]
        if mode == 'Weapon' or mode == 'Worn' then
            local kind = df.item_type[inv.item:getType()]
            -- clothing is also ARMOR; only rated armour counts
            if kind ~= 'ARMOR' or inv.item.subtype.armorlevel > 0 then worn[kind] = true end
        end
    end
    local missing = {}
    for _, g in ipairs(GEAR) do
        if not worn[g[2]] then missing[#missing + 1] = g[1] end
    end
    if #missing > 0 then
        return { id = u.id, name = util.unit_brief(u).name, missing = missing }
    end
end

local function loose_artifacts()
    local out = {}
    for _, it in ipairs(df.global.world.items.other.IN_PLAY) do
        local f = it.flags
        if f.artifact and not (f.in_building or f.in_job or f.trader or f.removed or f.construction) then
            -- carried or worn is fine; lying on the floor or in a bin is not on show
            if not f.in_inventory or dfhack.items.getContainer(it) then
                local x, y, z = dfhack.items.getPosition(it)
                if x and dfhack.maps.isTileVisible(x, y, z) then
                    local des = dfhack.maps.getTileFlags(x, y, z)
                    out[#out + 1] = { id = it.id, name = util.utf8(dfhack.items.getDescription(it, 0, true)),
                        pos = { x = x, y = y, z = z }, outside = des.outside }
                end
            end
        end
    end
    return out
end

local function alerts()
    local out = {}
    for _, a in ipairs(df.global.world.status.announcement_alert) do
        local n = #a.announcement_id + #a.report_unid
        if n > 0 then
            local kind = df.announcement_alert_type[a.type] or tostring(a.type)
            out[#out + 1] = { kind = kind, count = n }
        end
    end
    return out
end

M["fort.attention"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local wounded, soldiers = {}, {}
    for _, u in ipairs(dfhack.units.getCitizens()) do
        wounded[#wounded + 1] = hurt(u)
        if u.military.squad_id >= 0 then soldiers[#soldiers + 1] = unarmed(u) end
    end
    local hospital = false
    for _, loc in ipairs(df.global.world.world_data.active_site[0].buildings) do
        if loc:getType() == df.abstract_building_type.HOSPITAL and not loc.flags.DOES_NOT_EXIST then
            hospital = true
        end
    end
    local pending = {}
    for _, id in ipairs(df.global.plotinfo.petitions) do pending[#pending + 1] = id end
    return {
        wounded = wounded, hospital = hospital,
        petitions_pending = #pending,
        soldiers_missing_gear = soldiers,
        loose_artifacts = loose_artifacts(),
        alerts = alerts(),
    }
end

M._meta = {
    ["fort.attention"] = { read = true, description = "What needs a decision: wounded, unanswered petitions, soldiers missing gear, artifacts lying loose, open alert groups", params = {} },
}

return M
