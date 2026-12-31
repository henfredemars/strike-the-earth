-- Petitions: what the game's Petitions screen shows. Answering means pressing its
-- Approve or Deny button, which is bin/dfctl's job (petitions.answer_ui).
local util = require('dfctl.util')
local M = {}

local function party(a)
    for _, p in ipairs(a.parties) do
        for _, h in ipairs(p.histfig_ids) do
            local hf = df.historical_figure.find(h)
            if hf then return util.english(hf.name), df.profession[hf.profession] end
        end
        for _, e in ipairs(p.entity_ids) do
            local en = df.historical_entity.find(e)
            if en and en.id ~= df.global.plotinfo.group_id then return util.english(en.name) end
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

-- What still stands between a promised temple or guildhall and the game
-- counting it: the right place, its value, and for a temple a priest.
local function unmet(a, row)
    local want = a.details[0].data.Location
    local temple = want.type == df.abstract_building_type.TEMPLE
    local best, place
    for _, l in ipairs(df.global.world.world_data.active_site[0].buildings) do
        local ok = l:getType() == want.type and not l.flags.DOES_NOT_EXIST
        if ok and temple then
            ok = l.deity_type == want.deity_type and l.deity_data.Religion == want.deity_data.Religion
        elseif ok then
            ok = l.contents.profession == want.profession
        end
        if ok and (not best or l.contents.location_value > best) then
            best, place = l.contents.location_value, l.id
        end
    end
    row.best_value = best
    if not place then
        return { temple and ('no temple dedicated to them: zone.create type=Temple petition=%d'):format(a.id)
            or ('no guildhall for them: zone.create type=MeetingHall location=guildhall profession=%s')
                :format(row.profession_hall or '?') }
    end
    local missing = {}
    if best < row.needs_value then
        missing[#missing + 1] = ('location %d is worth %d of %d: add valuable furniture (recounted about weekly)')
            :format(place, best, row.needs_value)
    end
    if temple then
        for _, l in ipairs(require('dfctl.ops.zone')._locations()) do
            local p = l.id == place and l.priesthood
            if p then
                missing[#missing + 1] = ('priesthood not recognized, which is what keeps the promise: '
                    .. 'zone.assign_priest location=%d unit_id=N (an adult follower; needs the value above and '
                    .. '10 citizen followers, now %d)'):format(place, p.members)
            end
        end
    end
    return missing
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
            -- the script reads every agreement as a location one; keep those that are
            local d = a.details[0]
            if not waiting[a.id] and d and d.type == df.agreement_details_type.Location then
                promised[#promised + 1] = brief(a)
            end
        end
    end
    for _, p in ipairs(promised) do
        p.missing = unmet(df.agreement.find(p.id), p)
        if #p.missing == 0 then p.missing = { 'nothing seen: the game has not counted it yet' } end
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

-- For the turn report, so a petition can be answered without listing them first.
function M._pending()
    local out = {}
    for _, id in ipairs(df.global.plotinfo.petitions) do
        local a = df.agreement.find(id)
        if a then out[#out + 1] = brief(a) end
    end
    return out
end

M._meta = {
    ["petitions.list"] = { read = true, description = "Petitions waiting for an answer, and temples or guildhalls promised, each with what is still missing. Answer with petitions.answer_ui id=N answer=approve|deny", params = {} },
    ["petitions.select_ui"] = { read = false, description = "Pick a petition on the open petitions screen (petitions.answer_ui does this and then presses the button)", params = { "id" } },
}

return M
