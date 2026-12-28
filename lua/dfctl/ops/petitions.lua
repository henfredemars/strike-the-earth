-- Petitions: what the game's Petitions screen shows. Answering means pressing its
-- Approve or Deny button, which is bin/dfctl's job (petitions.answer_ui).
local util = require('dfctl.util')
local M = {}

local function english(name)
    return util.utf8(dfhack.translation.translateName(name, true))
end

local function party(a)
    for _, p in ipairs(a.parties) do
        for _, h in ipairs(p.histfig_ids) do
            local hf = df.historical_figure.find(h)
            if hf then return english(hf.name), df.profession[hf.profession] end
        end
        for _, e in ipairs(p.entity_ids) do
            local en = df.historical_entity.find(e)
            if en and en.id ~= df.global.plotinfo.group_id then return english(en.name) end
        end
    end
end

local function brief(a)
    local who, profession = party(a)
    local d = a.details[0]
    local out = { id = a.id, kind = d and df.agreement_details_type[d.type], who = who, profession = profession }
    if d then
        out.year = d.year
        out.days_waiting = math.floor(((df.global.cur_year - d.year) * 403200
            + df.global.cur_year_tick - d.year_tick) / 1200)
    end
    if out.kind == 'Location' then
        out.wants = df.abstract_building_type[d.data.Location.type]
        -- per the wiki: the value the place must reach (higher on a hard economy)
        out.needs_value = d.data.Location.tier > 1 and 10000 or 2000
        local prof = d.data.Location.profession
        if prof >= 0 then out.profession_hall = df.profession[prof] end
    end
    return out
end

M["petitions.list"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local pending = {}
    for _, id in ipairs(df.global.plotinfo.petitions) do
        local a = df.agreement.find(id)
        if a then pending[#pending + 1] = brief(a) end
    end
    -- temples and guildhalls already promised but not yet provided
    local promised = {}
    local temples, halls = reqscript('list-agreements').get_fort_agreements(true)
    local waiting = {}
    for _, p in ipairs(pending) do waiting[p.id] = true end
    for _, list in ipairs({ temples, halls }) do
        for _, a in ipairs(list) do
            if not waiting[a.id] then promised[#promised + 1] = brief(a) end
        end
    end
    local places = require('dfctl.ops.zone')._locations()
    for _, p in ipairs(promised) do
        for _, l in ipairs(places) do
            if l.type == p.wants then p.best_value = math.max(p.best_value or 0, l.value) end
        end
    end
    local screen = df.global.game.main_interface.petitions
    return { count = #pending, petitions = pending, promised = promised, screen_open = screen.open }
end

-- the same as clicking the petition's name in the screen's left-hand list
M["petitions.select_ui"] = function(args, ctx)
    local screen = df.global.game.main_interface.petitions
    if not screen.open then return nil, 'the petitions screen is not open (petitions.answer_ui opens it)' end
    local id, e = util.integer(args.id, 'id', { min = 0 })
    if not id then return nil, e end
    for _, have in ipairs(screen.agreement_id) do
        if have == id then
            screen.selected_agreement_id = id
            return { selected = id }
        end
    end
    return nil, 'petition ' .. id .. ' is not on the screen (see petitions.list)'
end

M._meta = {
    ["petitions.list"] = { read = true, description = "Petitions waiting for an answer, and temples or guildhalls promised but not built. Answer with petitions.answer_ui id=N answer=approve|deny", params = {} },
    ["petitions.select_ui"] = { read = false, description = "Pick a petition on the open petitions screen (petitions.answer_ui does this and then presses the button)", params = { "id" } },
}

return M
