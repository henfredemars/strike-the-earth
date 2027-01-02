-- Crimes, interviews and convictions: the Justice screen in code.
--
-- The game keeps one record per crime in world.crimes.all, including who really
-- did it (crime.criminal). The player is never shown that, so nothing here may
-- read it: only what was discovered, what witnesses said, who has been accused
-- and what suspects admitted.
--
-- Interviews are scheduled from code. Convicting is left to the screen (see
-- justice.convict_ui in bin/dfctl) because one click also writes history.
local util = require('dfctl.util')

local M = {}

-- The name of the post that does the sheriff's work in this fort now.
local function post_name()
    local e = util.fort_entity()
    for _, p in ipairs(e.positions.own) do
        if p.code == 'SHERIFF' and p.flags.HAS_BEEN_REPLACED then return 'CAPTAIN_OF_THE_GUARD' end
    end
    return 'SHERIFF'
end

-- The sheriff, or the captain of the guard the post becomes in a larger fort.
-- Without one, no crime is looked into and no interview happens.
local function officer()
    for _, code in ipairs({ 'CAPTAIN_OF_THE_GUARD', 'SHERIFF' }) do
        local u = (dfhack.units.getUnitsByNobleRole(code) or {})[1]
        if u then return u end
    end
end

-- The fort's crimes that the player knows of, oldest first. An undiscovered
-- one has no discovery year.
local function known_crimes()
    local out = {}
    for _, c in ipairs(df.global.world.crimes.all) do
        if c.site == df.global.plotinfo.site_id and c.discovered_year >= 0 then out[#out + 1] = c end
    end
    table.sort(out, function(a, b) return a.id < b.id end)
    return out
end

local function known_crime(id)
    for _, c in ipairs(known_crimes()) do
        if c.id == id then return c end
    end
end

local function figure_name(hfid)
    local hf = hfid and hfid >= 0 and df.historical_figure.find(hfid)
    return hf and util.utf8(dfhack.translation.translateName(hf.name)) or nil
end

-- One row of justice.cases.
local function case_brief(c)
    local row = { case = c.id, crime = df.crime_type[c.mode], year = c.discovered_year }
    local item = c.item_id >= 0 and df.item.find(c.item_id)
    if item then row.item = util.utf8(dfhack.items.getReadableDescription(item)) end
    row.victim = figure_name(c.victim_hf.historical_hfid)
    if c.accused >= 0 then row.accused = figure_name(c.accused_hf.historical_hfid) end
    row.status = c.accused >= 0 and 'closed' or 'unsolved'
    -- who saw what: the witness and whom they named
    local seen = {}
    for _, w in ipairs(c.witnesses) do
        seen[#seen + 1] = { witness = figure_name(w.witness_ihf.historical_hfid),
            accuses = figure_name(w.accused_ihf.historical_hfid) }
    end
    if #seen > 0 then row.witnesses = seen end
    -- crime.reports holds the interviews still to be held
    local waiting = {}
    for _, r in ipairs(c.reports) do waiting[#waiting + 1] = figure_name(r.historical_hfid) end
    if #waiting > 0 then row.interviews_scheduled = waiting end
    return row
end

M["justice.cases"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local rows = {}
    for _, c in ipairs(known_crimes()) do rows[#rows + 1] = case_brief(c) end
    local u = officer()
    return { cases = rows, officer = u and util.unit_name(u) or nil,
        note = not u and ('no ' .. post_name() .. ': nobles.assign position=' .. post_name() .. ' unit_id=N (best at intimidation and persuasion)') or nil }
end

-- A living person the screen would list as a suspect.
local function suspect(args)
    local id, e = util.integer(args.unit_id, 'unit_id', { min = 0 })
    if not id then return nil, e end
    local u = df.unit.find(id)
    if not u or not dfhack.units.isActive(u) or dfhack.units.isDead(u) or u.hist_figure_id < 0
            or not (dfhack.units.isCitizen(u) or dfhack.units.isResident(u) or dfhack.units.isVisiting(u)) then
        return nil, ('unit %d is not a citizen, resident or visitor who is here'):format(id)
    end
    if dfhack.units.isBaby(u) then return nil, ('unit %d is a baby, whom the screen does not list'):format(id) end
    return u
end

local function unsolved_case(args)
    local id, e = util.integer(args.case, 'case', { min = 0 })
    if not id then return nil, e end
    local c = known_crime(id)
    if not c then return nil, ('no known case %d (justice.cases)'):format(id) end
    if c.accused >= 0 then return nil, ('case %d is closed: someone was already convicted'):format(id) end
    return c
end

M["justice.interrogate"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local c, ce = unsolved_case(args)
    if not c then return nil, ce end
    local u, ue = suspect(args)
    if not u then return nil, ue end
    for _, r in ipairs(c.reports) do
        if r.historical_hfid == u.hist_figure_id then
            return nil, util.unit_name(u) .. ' is already to be interviewed about this case'
        end
    end
    -- exactly what the screen's Interrogate click adds: the suspect's figure, as
    -- seen and as they really are, with no false identity
    c.reports:insert('#', { new = df.incident_hfid, hfid = -1,
        visual_hfid = u.hist_figure_id, historical_hfid = u.hist_figure_id })
    local o = officer()
    if not o then ctx.warn('there is nobody to hold the interview: nobles.assign position=' .. post_name() .. ' unit_id=N') end
    return { case = c.id, suspect = util.unit_name(u), officer = o and util.unit_name(o) or nil,
        next = 'once time has passed: justice.reports' }
end

M["justice.reports"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local limit, le = util.integer(args.limit or 10, 'limit', { min = 1, max = 200 })
    if not limit then return nil, le end
    local all, rows = df.global.world.status.interrogation_reports, {}
    -- newest first
    for i = #all - 1, math.max(0, #all - limit), -1 do
        local r, text = all[i], {}
        for _, line in ipairs(r.details) do text[#text + 1] = util.utf8(line.value) end
        rows[#rows + 1] = { title = util.utf8(r.title), officer = util.utf8(r.officer_name),
            text = table.concat(text, ' '),
            confessed_crimes = #r.confessed_target_crime_id > 0 and #r.confessed_target_crime_id or nil,
            revealed_plots = #r.revealed_agreement_id > 0 and #r.revealed_agreement_id or nil }
    end
    return { count = #all, reports = rows }
end

-- What justice.convict_ui needs to find the right rows on the screen.
M["justice.conviction_target"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local c, ce = unsolved_case(args)
    if not c then return nil, ce end
    local u, ue = suspect(args)
    if not u then return nil, ue end
    local unsolved, index = 0, nil
    for _, other in ipairs(known_crimes()) do
        if other.accused < 0 then
            if other.id == c.id then index = unsolved end
            unsolved = unsolved + 1
        end
    end
    local hf = df.historical_figure.find(u.hist_figure_id)
    -- the screen lists people by name without any nickname
    local name = util.utf8(dfhack.translation.translateName(hf.name)):gsub(' *"[^"]*"', '')
    return { name = name, index = index, unsolved = unsolved }
end

-- For the turn report: how many cases still want someone, and who looks into them.
function M._open()
    local unsolved = 0
    for _, c in ipairs(known_crimes()) do
        if c.accused < 0 then unsolved = unsolved + 1 end
    end
    return { unsolved = unsolved, officer = officer() ~= nil }
end

M._meta = {
    ["justice.cases"] = { read = true, description = "Crimes the fort knows of: what was taken, witnesses, who is accused, interviews waiting, and whether there is a sheriff", params = {} },
    ["justice.interrogate"] = { read = false, description = "Have the sheriff question a citizen, resident or visitor about a case; harmless to the innocent. Result comes later in justice.reports", params = { "case", "unit_id" } },
    ["justice.reports"] = { read = true, description = "What interrogations found, newest first", params = { "limit=10" } },
    ["justice.conviction_target"] = { read = true, description = "Used by justice.convict_ui to find a case and a suspect on the screen", params = { "case", "unit_id" } },
}

return M
