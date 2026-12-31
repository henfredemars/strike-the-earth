-- Test/debug-only operations. The dispatcher rejects these unless DF_TEST_MODE=1
-- (only the disposable test profile sets it).
local util = require('dfctl.util')
local M = {}

local function requires_test(ctx)
    if not ctx.test_mode then
        return nil, 'test operation requires the disposable test profile (bin/df-up --test)'
    end
    return true
end

local ALLOWED_COMMANDS = {
    createitem = true, growcrops = true, ['build-now'] = true,
    spawnunit = true, teleport = true, fastdwarf = true, ['remove-stress'] = true,
    ['full-heal'] = true, ['fillneeds'] = true, ['make-legendary'] = true,
    ['remove-wear'] = true, clean = true, autodump = true, cleanowned = true,
    stripcaged = true, tame = true, ['immortal-cravings'] = true, force = true,
}

M["test.create_item"] = function(args, ctx)
    local ok, err = requires_test(ctx)
    if not ok then return nil, err end
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local item, e = util.str(args.item, 'item', { minlen = 1 }); if not item then return nil, e end
    local material, e2 = util.str(args.material, 'material', { minlen = 1 }); if not material then return nil, e2 end
    local count, ce = util.integer(args.count or 1, 'count', { min = 1, max = 1000 })
    if not count then return nil, ce end
    local before = #df.global.world.items.all
    local out = ''
    local kind, token = item:upper():match('^([^:]+):?(.*)$')
    local itype = df.item_type[kind]
    local mi = dfhack.matinfo.find(material:upper())
    local subtype = args.subtype or -1
    if token ~= '' then subtype = dfhack.items.findSubtype(item:upper()) end
    if kind == 'PLANT_GROWTH' and mi and mi.plant then
        for i, g in ipairs(mi.plant.growths) do
            if g.mat_type == mi.type then subtype = i; break end
        end
    end
    local unit = dfhack.units.getCitizens()[1]
    local ids = {}
    if itype and mi and unit then
        for _ = 1, count do
            local ok, items = pcall(dfhack.items.createItem, unit, itype, subtype, mi.type, mi.index)
            for _, it in ipairs(ok and items or {}) do ids[#ids + 1] = it.id end
        end
    else
        out = dfhack.run_command_silent('createitem', item, material, tostring(count))
    end
    local after = #df.global.world.items.all
    return {
        test_only = true, item = item, material = material, count = count,
        items_before = before, items_after = after, created = after - before, ids = ids,
        output = util.utf8(tostring(out or '')),
    }
end

-- Give an animal an owner (or take it away with owner=-1), to test what is refused for pets.
M["test.set_pet"] = function(args, ctx)
    local ok, err = requires_test(ctx)
    if not ok then return nil, err end
    local u = df.unit.find(tonumber(args.id) or -1)
    if not u then return nil, 'no unit with id ' .. tostring(args.id) end
    u.relationship_ids.PetOwner = tonumber(args.owner) or -1
    return { test_only = true, id = u.id, owner = u.relationship_ids.PetOwner }
end

M["test.move_item"] = function(args, ctx)
    local ok, err = requires_test(ctx)
    if not ok then return nil, err end
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local id, e = util.integer(args.id, 'id', { min = 0 }); if not id then return nil, e end
    local item = df.item.find(id)
    if not item then return nil, 'no item with id ' .. id end
    local pos, pe = util.pos(args)
    if not pos then return nil, pe end
    if not dfhack.items.moveToGround(item, xyz2pos(pos.x, pos.y, pos.z)) then
        return nil, 'could not move item ' .. id
    end
    return { test_only = true, id = id, pos = pos }
end

M["test.announce"] = function(args, ctx)
    local ok, err = requires_test(ctx)
    if not ok then return nil, err end
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local text, e = util.str(args.text, 'text', { minlen = 1, maxlen = 200 }); if not text then return nil, e end
    local ok2, res = pcall(dfhack.gui.showAnnouncement, text, COLOR_YELLOW, true)
    if not ok2 then return nil, 'showAnnouncement failed: ' .. tostring(res) end
    return { test_only = true, announced = true, text = text }
end

-- Finish one pending building at once: create its materials, attach them to the
-- construction job, then run build-now on that tile only.
M["test.finish_building"] = function(args, ctx)
    local ok, err = requires_test(ctx)
    if not ok then return nil, err end
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local id, e = util.integer(args.id, 'id', { min = 0 }); if not id then return nil, e end
    local bld = df.building.find(id)
    if not bld then return nil, 'no building with id ' .. id end
    local job = bld.jobs[0]
    if not job then return nil, 'building ' .. id .. ' has no pending job' end
    local unit = dfhack.units.getCitizens()[1]
    local stone = dfhack.matinfo.find('GRANITE')
    for idx, filter in ipairs(job.job_items.elements) do
        local itype = filter.item_type >= 0 and filter.item_type or df.item_type.BOULDER
        for _ = 1, filter.quantity do
            local items = dfhack.items.createItem(unit, itype, -1, stone.type, stone.index)
            local item = items and items[1]
            if not item or not dfhack.job.attachJobItem(job, item, df.job_role_type.Hauled, idx, -1) then
                return nil, 'could not attach a ' .. tostring(df.item_type[itype]) .. ' to building ' .. id
            end
        end
        filter.quantity = 0 -- build-now treats a positive quantity as items still pending
    end
    local pos = ('%d,%d,%d'):format(bld.x1, bld.y1, bld.z)
    local out = dfhack.run_command_silent('build-now', pos, pos)
    if bld:getBuildStage() < bld:getMaxBuildStage() then
        return nil, 'building ' .. id .. ' is still unfinished: ' .. util.utf8(tostring(out or ''))
    end
    return { test_only = true, id = id, finished = true }
end

M["test.command"] = function(args, ctx)
    local ok, err = requires_test(ctx)
    if not ok then return nil, err end
    local cmd, e = util.str(args.command, 'command', { minlen = 1 }); if not cmd then return nil, e end
    if not ALLOWED_COMMANDS[cmd] then
        return nil, 'command not in test allowlist: ' .. cmd .. '; allowed: ' .. table.concat(util.sorted_keys(ALLOWED_COMMANDS), ', ')
    end
    local cargs = args.args or {}
    if type(cargs) ~= 'table' then return nil, 'args must be an array of command arguments' end
    local call = {}
    for i, v in ipairs(cargs) do call[i] = tostring(v) end
    local ok2, out = pcall(dfhack.run_command_silent, cmd, table.unpack(call))
    if not ok2 then return nil, 'command failed: ' .. tostring(out) end
    return { test_only = true, command = cmd, args = call, output = util.utf8(tostring(out or '')) }
end

M["test.set_bookkeeper"] = function(args, ctx)
    local ok, err = requires_test(ctx)
    if not ok then return nil, err end
    local n, e = util.integer(args.precision, 'precision', { min = 0 }); if not n then return nil, e end
    df.global.plotinfo.nobles.bookkeeper_precision = n
    return { test_only = true, precision = n }
end

-- A residency petition from one of the dwarves, shaped like the game's own.
M["test.create_petition"] = function(args, ctx)
    local ok, err = requires_test(ctx)
    if not ok then return nil, err end
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local kind = tostring(args.kind or 'residency'):lower()
    local unit = dfhack.units.getCitizens()[1]
    -- who asks: a citizen for residency; an organisation for a temple or guildhall
    local party, religion = { 'histfig_ids', unit.hist_figure_id }, nil
    if kind ~= 'residency' then
        if kind ~= 'temple' and kind ~= 'guildhall' then return nil, 'kind must be residency, temple or guildhall' end
        -- a temple is asked for by the religion most citizens belong to, so that
        -- a priest can be recognized; a guildhall by any guild
        local found
        if kind == 'temple' then
            local count, best = {}, 0
            for _, u in ipairs(dfhack.units.getCitizens()) do
                local hf = df.historical_figure.find(u.hist_figure_id)
                for _, link in ipairs(hf and hf.entity_links or {}) do
                    local e = df.historical_entity.find(link.entity_id)
                    if e and e.type == df.historical_entity_type.Religion then
                        count[e.id] = (count[e.id] or 0) + 1
                        if count[e.id] > best then found, best = e.id, count[e.id] end
                    end
                end
            end
            religion = found
        else
            for _, e in ipairs(df.global.world.entities.all) do
                if e.type == df.historical_entity_type.Guild then found = e.id break end
            end
        end
        -- the game ignores Approve unless a religion or a guild is asking
        if not found then return nil, 'this world has no organisation that could ask' end
        party = { 'entity_ids', found }
    end
    local a = df.agreement:new()
    a.id = df.global.agreement_next_id
    for i, fill in ipairs({ party, { 'entity_ids', df.global.plotinfo.group_id } }) do
        local p = df.agreement_party:new()
        p.id = i - 1
        p[fill[1]]:insert('#', fill[2])
        a.parties:insert('#', p)
    end
    a.next_party_id = 2
    local d = df.agreement_details:new()
    d.id = 0
    d.year, d.year_tick = df.global.cur_year, df.global.cur_year_tick
    if kind == 'residency' then
        d.type = df.agreement_details_type.Residency
        d.data.Residency = df.agreement_details_data_residency:new()
        d.data.Residency.applicant, d.data.Residency.government = 0, 1
        d.data.Residency.reason = df.history_event_reason.scholarship
        d.data.Residency.site = df.global.plotinfo.site_id
        d.data.Residency.end_year = -1
    else
        d.type = df.agreement_details_type.Location
        local l = df.agreement_details_data_location:new()
        l.applicant, l.government, l.site = 0, 1, df.global.plotinfo.site_id
        l.tier = 1
        if kind == 'temple' then
            l.type = df.abstract_building_type.TEMPLE
            l.deity_type = df.religious_practice_type.RELIGION_ENID
            l.deity_data.Religion = religion
            l.profession = -1
        else
            l.type = df.abstract_building_type.GUILDHALL
            l.deity_type = -1
            l.deity_data.Deity = -1
            l.profession = df.profession.MASON
        end
        d.data.Location = l
    end
    a.details:insert('#', d)
    a.next_details_id = 1
    a.flags.petition_not_accepted = true
    df.agreement.get_vector():insert('#', a)
    df.global.agreement_next_id = a.id + 1
    df.global.plotinfo.petitions:insert('#', a.id)
    return { test_only = true, id = a.id, unit_id = unit.id }
end

M["test.create_mandate"] = function(args, ctx)
    local m = df.mandate:new()
    m.mode = df.mandate_type.Make
    m.item_type = df.item_type.DOOR
    m.amount_total, m.amount_remaining, m.timeout_limit = 2, 2, 1200
    df.global.world.mandates.all:insert('#', m)
    return { index = #df.global.world.mandates.all - 1 }
end

M["test.set_health"] = function(args, ctx)
    local ok, err = requires_test(ctx)
    if not ok then return nil, err end
    local id, e = util.integer(args.id, 'id', { min = 0 }); if not id then return nil, e end
    local u = df.unit.find(id)
    if not u then return nil, 'no unit with id ' .. id end
    local on, be = util.bool_arg(args.needs_diagnosis, 'needs_diagnosis', true)
    if on == nil then return nil, be end
    if not u.health then u.health = df.unit_health_info:new(); u.health.unit_id = u.id end
    -- One entry per body part: the game indexes it without looking, and a record
    -- left empty here segfaults it weeks of game time after the save is reloaded.
    u.health.body_part_flags:resize(#u.body.components.body_part_status)
    u.health.flags.rq_diagnosis = on
    return { test_only = true, id = id, needs_diagnosis = on }
end

M["test.set_artifact"] = function(args, ctx)
    local ok, err = requires_test(ctx)
    if not ok then return nil, err end
    local id, e = util.integer(args.id, 'id', { min = 0 }); if not id then return nil, e end
    local item = df.item.find(id)
    if not item then return nil, 'no item with id ' .. id end
    local on, be = util.bool_arg(args.artifact, 'artifact', true)
    if on == nil then return nil, be end
    item.flags.artifact = on
    return { test_only = true, id = id, artifact = on }
end

M["test.set_stack"] = function(args, ctx)
    local ok, err = requires_test(ctx)
    if not ok then return nil, err end
    local id, e = util.integer(args.id, 'id', { min = 0 }); if not id then return nil, e end
    local item = df.item.find(id)
    if not item then return nil, 'no item with id ' .. id end
    local n, ne = util.integer(args.size, 'size', { min = 1, max = 10000 }); if not n then return nil, ne end
    local before = item:getStackSize()
    item:setStackSize(n)
    return { test_only = true, id = id, size = n, was = before }
end

M._meta = {
    ["test.set_stack"] = { read = false, test_only = true, player_equivalent = false, description = "TEST ONLY: set how many an item stack holds", params = { "id", "size" } },
    ["test.set_bookkeeper"] = { read = false, test_only = true, player_equivalent = false, description = "TEST ONLY: set how far the bookkeeper's counting has got", params = { "precision" } },
    ["test.move_item"] = { read = false, test_only = true, player_equivalent = false, description = "TEST ONLY: put an item on any tile", params = { "id", "x", "y", "z" } },
    ["test.create_item"] = { read = false, test_only = true, player_equivalent = false, description = "TEST ONLY: create items with DFHack createitem", params = { "item", "material", "count", "subtype" } },
    ["test.command"] = { read = false, test_only = true, player_equivalent = false, description = "TEST ONLY: run an allowlisted DFHack cheat command", params = { "command", "args" } },
    ["test.finish_building"] = { read = false, test_only = true, player_equivalent = false, description = "TEST ONLY: attach new materials to a pending building and complete it", params = { "id" } },
    ["test.create_petition"] = { read = false, test_only = true, player_equivalent = false, description = "TEST ONLY: add a pending petition: kind=residency (default), temple or guildhall", params = { "kind" } },
    ["test.create_mandate"] = { read = false, test_only = true, player_equivalent = false, description = "TEST ONLY: add a mandate to make two doors", params = {} },
    ["test.set_health"] = { read = false, test_only = true, player_equivalent = false, description = "TEST ONLY: mark a unit as needing diagnosis", params = { "id", "needs_diagnosis" } },
    ["test.set_pet"] = { read = false, test_only = true, player_equivalent = false, description = "TEST ONLY: give an animal an owner, or owner=-1 to free it", params = { "id", "owner" } },
    ["test.set_artifact"] = { read = false, test_only = true, player_equivalent = false, description = "TEST ONLY: flag an item as an artifact, or not", params = { "id", "artifact" } },
    ["test.announce"] = { read = false, test_only = true, player_equivalent = false, description = "TEST ONLY: emit a notice/report to test notice-bail behavior", params = { "text" } },
}

return M
