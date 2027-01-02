-- Jobs and manager work orders, and why something is not getting done.
-- A job is one task a dwarf does now; a work order is the manager's standing
-- request, which turns into workshop jobs.
local util = require('dfctl.util')
local utils = require('utils')
local M = {}

local function job_caption(job)
    local cap = nil
    pcall(function() cap = df.job_type.attrs[job.job_type].caption end)
    return cap and util.utf8(cap) or tostring(df.job_type[job.job_type])
end

local function building_ref(b)
    if not b then return nil end
    local out = { id = b.id, type = tostring(df.building_type[b:getType()]) }
    pcall(function() out.subtype = b:getSubtype() end)
    pcall(function() local n = b:getName(); if n and n ~= '' then out.name = util.utf8(n) end end)
    return out
end

local function reaction_of(job)
    if job.reaction_name == '' then return nil end
    for _, r in ipairs(df.global.world.raws.reactions.reactions) do
        if r.code == job.reaction_name then return r end
    end
end

local function job_brief(job)
    local worker = nil
    pcall(function() worker = dfhack.job.getWorker(job) end)
    local holder = nil
    pcall(function() holder = dfhack.job.getHolder(job) end)
    local out = {
        id = job.id,
        type = tostring(df.job_type[job.job_type]),
        name = job_caption(job),
        job_type = job.job_type,
        pos = { x = job.pos.x, y = job.pos.y, z = job.pos.z },
        worker_id = worker and worker.id or nil,
        worker_name = worker and util.unit_name(worker) or nil,
        building = building_ref(holder),
        suspended = job.flags.suspend and true or false,
        working = job.flags.working and true or false,
        ["repeat"] = job.flags["repeat"] and true or false,
        by_manager = job.flags.by_manager and true or false,
        item_lost = job.flags.item_lost and true or false,
        order_id = job.order_id ~= -1 and job.order_id or nil,
        item_subtype = (job.item_subtype and job.item_subtype ~= -1) and job.item_subtype or nil,
    }
    local reaction = reaction_of(job)   -- or every smelter and still job reads "Custom Reaction"
    if reaction then out.name, out.reaction = util.utf8(reaction.name), reaction.code end
    return out
end

local function iterate_jobs()
    local out = {}
    for _, job in utils.listpairs(df.global.world.jobs.list) do out[#out + 1] = job end
    return out
end

local function find_job(id)
    for _, job in ipairs(iterate_jobs()) do
        if job.id == id then return job end
    end
    return nil
end

M["jobs.list"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local limit, le = util.integer(args.limit or 200, 'limit', { min = 1, max = 2000 })
    if not limit then return nil, le end
    local worker_id = nil
    if args.worker_id ~= nil then
        worker_id, le = util.integer(args.worker_id, 'worker_id', { min = 0 })
        if worker_id == nil then return nil, le end
    end
    local building_id = nil
    if args.building_id ~= nil then
        building_id, le = util.integer(args.building_id, 'building_id', { min = 0 })
        if building_id == nil then return nil, le end
    end
    local manager_only, moe = util.bool_arg(args.manager_only, 'manager_only', false)
    if manager_only == nil then return nil, moe end
    local suspended_only, soe = util.bool_arg(args.suspended_only, 'suspended_only', false)
    if suspended_only == nil then return nil, soe end
    local out = {}
    for _, job in ipairs(iterate_jobs()) do
        local b = job_brief(job)
        local keep = true
        if worker_id ~= nil and b.worker_id ~= worker_id then keep = false end
        if building_id ~= nil and (not b.building or b.building.id ~= building_id) then keep = false end
        if args.type and not (b.type == args.type or b.name == args.type) then keep = false end
        if manager_only and not b.by_manager then keep = false end
        if suspended_only and not b.suspended then keep = false end
        if keep then out[#out + 1] = b end
    end
    table.sort(out, function(a, b) return a.id < b.id end)
    local total = #out
    if total > limit then for i = total, limit + 1, -1 do out[i] = nil end end
    return { count = total, returned = #out, jobs = out }
end

M["jobs.detail"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local id, e = util.integer(args.id, 'id', { min = 0 }); if not id then return nil, e end
    local job = find_job(id)
    if not job then return nil, 'no job with id ' .. id end
    local out = job_brief(job)
    out.required_items = {}
    do
        local ok_items, items = pcall(function() return job.job_items.elements end)
        if ok_items and items then
            for i = 0, #items - 1 do
                local ji = items[i]
                if ji then
                    local item_out = {}
                    pcall(function() if ji.item_type and ji.item_type ~= -1 then item_out.item_type = tostring(df.item_type[ji.item_type]) end end)
                    pcall(function() if ji.item_subtype and ji.item_subtype ~= -1 then item_out.item_subtype = ji.item_subtype end end)
                    pcall(function() item_out.quantity = ji.quantity end)
                    pcall(function() item_out.vector_id = ji.vector_id ~= 0 and tostring(df.job_item_vector_id[ji.vector_id] or ji.vector_id) or nil end)
                    pcall(function() if ji.reaction_id ~= -1 then item_out.reaction_id = ji.reaction_id end end)
                    pcall(function() if ji.reagent_index ~= -1 then item_out.reagent_index = ji.reagent_index end end)
                    pcall(function()
                        local contains = {}
                        for c = 0, #ji.contains - 1 do contains[#contains + 1] = ji.contains[c] end
                        if #contains > 0 then item_out.contains = contains end
                    end)
                    local flags = {}
                    for _, key in ipairs({ 'flags1', 'flags2', 'flags3', 'flags4', 'flags5' }) do
                        pcall(function()
                            local ft = ji[key]
                            if ft then
                                for k, v in pairs(ft) do
                                    if v == true then flags[#flags + 1] = tostring(k) end
                                end
                            end
                        end)
                    end
                    table.sort(flags)
                    if #flags > 0 then item_out.flags = flags end
                    out.required_items[#out.required_items + 1] = item_out
                end
            end
        end
    end
    out.claimed_items = {}
    pcall(function()
        for i = 0, #job.items - 1 do
            local ref = job.items[i]
            if ref and ref.item then out.claimed_items[#out.claimed_items + 1] = { id = ref.item.id, type = tostring(ref.item._type) } end
        end
    end)
    return out
end

M["jobs.cancel"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local id, e = util.integer(args.id, 'id', { min = 0 }); if not id then return nil, e end
    local job = find_job(id)
    if not job then return nil, 'no job with id ' .. id end
    local desc = job_brief(job)
    local ok, res = pcall(dfhack.job.removeJob, job)
    if not ok then return nil, 'cancel failed: ' .. tostring(res) end
    return { id = id, type = desc.type, worker_id = desc.worker_id, cancelled = find_job(id) == nil }
end

M["jobs.suspend"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local id, e = util.integer(args.id, 'id', { min = 0 }); if not id then return nil, e end
    local job = find_job(id)
    if not job then return nil, 'no job with id ' .. id end
    local want, we = util.bool_arg(args.suspended, 'suspended', true)
    if want == nil then return nil, we end
    if want then
        job.flags.suspend = true
        job.flags.working = false
        pcall(dfhack.job.removeWorker, job, 0)
    else
        job.flags.suspend = false
    end
    local after = find_job(id)
    return { id = id, suspended = after and after.flags.suspend or false }
end

-- Why is this not happening? -----------------------------------------------
-- Read-only, and limited to items on revealed tiles like items.list.
local function filter_from_job_item(ji)
    local f = {}
    for _, key in ipairs({ 'item_type', 'item_subtype', 'mat_type', 'mat_index', 'vector_id', 'has_tool_use' }) do
        pcall(function() f[key] = ji[key] end)
    end
    for _, key in ipairs({ 'flags1', 'flags2', 'flags3', 'flags4', 'flags5' }) do
        pcall(function()
            local set = {}
            for k, v in pairs(ji[key]) do if v == true then set[tostring(k)] = true end end
            f[key] = set
        end)
    end
    return f
end

local function reachable_item(item)
    local ok, x, y, z = pcall(dfhack.items.getPosition, item)
    if not ok or not x then return false end
    return util.reachable_from_fort({ x = x, y = y, z = z }) == true
end

-- Count what could satisfy one job requirement, and why the rest cannot.
local function candidates(ji)
    local f = filter_from_job_item(ji)
    local matches = require('dfctl.ops.workshop')._item_matches_filter
    local revealed = require('dfctl.ops.items')._is_revealed
    local c = { of_type = 0, usable = 0, forbidden = 0, in_job = 0, trader = 0, held = 0,
        built_in = 0, unreachable = 0, wrong_kind = 0 }
    local vec = df.global.world.items.other.IN_PLAY
    for i = 0, #vec - 1 do
        local item = vec[i]
        local same = item and (not f.item_type or f.item_type < 0 or item:getType() == f.item_type)
        -- With no item type, only items that pass the filter are worth counting.
        if same and (f.item_type and f.item_type >= 0 or matches(item, f)) and revealed(item) then
            c.of_type = c.of_type + 1
            if item.flags.forbid or item.flags.dump then c.forbidden = c.forbidden + 1
            elseif item.flags.trader then c.trader = c.trader + 1
            elseif item.flags.in_job then c.in_job = c.in_job + 1
            elseif item.flags.in_inventory and dfhack.items.getHolderUnit(item) then c.held = c.held + 1   -- worn or carried
            elseif item.flags.in_building then c.built_in = c.built_in + 1
            elseif not matches(item, f) then c.wrong_kind = c.wrong_kind + 1
            elseif not reachable_item(item) then c.unreachable = c.unreachable + 1
            else c.usable = c.usable + 1 end
        end
    end
    return c
end

M._candidates = candidates   -- for strange moods: what is free for each demand

local function explain_job(job)
    local out = job_brief(job)
    local why = {}
    local claimed = {}
    pcall(function()
        for i = 0, #job.items - 1 do
            local idx = job.items[i].job_item_idx
            claimed[idx] = (claimed[idx] or 0) + 1
        end
    end)
    if out.suspended then why[#why + 1] = 'suspended (jobs.suspend id=' .. job.id .. ' suspended=false)' end
    if not out.worker_id then why[#why + 1] = 'no worker yet: check the labor is enabled and someone is free' end
    out.requirements = {}
    pcall(function()
        local elements = job.job_items.elements
        for i = 0, #elements - 1 do
            local ji = elements[i]
            local name = ji.item_type >= 0 and tostring(df.item_type[ji.item_type]) or 'item'
            local req = { item_type = name, quantity = ji.quantity, claimed = claimed[i] or 0 }
            local reaction = reaction_of(job)
            if reaction and ji.reagent_index >= 0 and ji.reagent_index < #reaction.reagents then
                req.reagent = reaction.reagents[ji.reagent_index].code
                if name == 'item' then name = req.reagent end
            end
            if req.claimed == 0 then
                req.candidates = candidates(ji)
                if req.candidates.usable == 0 then
                    local parts = {}
                    for _, k in ipairs({ 'forbidden', 'in_job', 'trader', 'held', 'built_in', 'unreachable', 'wrong_kind' }) do
                        if req.candidates[k] > 0 then parts[#parts + 1] = req.candidates[k] .. ' ' .. k end
                    end
                    why[#why + 1] = 'no usable ' .. name .. (#parts > 0 and (' (' .. table.concat(parts, ', ') .. ')') or ' exists')
                end
            end
            out.requirements[#out.requirements + 1] = req
        end
    end)
    if out.building then
        local ahead = 0
        for _, other in ipairs(iterate_jobs()) do
            local holder = dfhack.job.getHolder(other)
            if holder and holder.id == out.building.id and other.id < job.id then ahead = ahead + 1 end
        end
        if ahead > 0 then why[#why + 1] = ahead .. ' older job(s) ahead in building ' .. out.building.id end
    end
    out.why = why
    return out
end

local function explain_item(id)
    local item = df.item.find(id)
    if not item or not require('dfctl.ops.items')._is_revealed(item) then
        return nil, 'no item with id ' .. id
    end
    local out = { id = id, type = tostring(df.item_type[item:getType()]) }
    pcall(function() out.description = util.utf8(dfhack.items.getReadableDescription(item)) end)
    local x, y, z = dfhack.items.getPosition(item)
    out.pos = { x = x, y = y, z = z }
    out.reachable = reachable_item(item)
    local why = {}
    if item.flags.forbid then why[#why + 1] = 'forbidden (items.set_flag flag=forbid enabled=false)' end
    if item.flags.dump then why[#why + 1] = 'marked for dumping' end
    if item.flags.trader then why[#why + 1] = 'belongs to a caravan' end
    if item.flags.in_building then why[#why + 1] = 'part of a building' end
    if not out.reachable then why[#why + 1] = 'no walking path from the fort' end
    local container = dfhack.items.getContainer(item)
    if container then out.container_id = container.id end
    local holder = dfhack.items.getHolderUnit(item)
    if holder then
        out.held_by = holder.id
        why[#why + 1] = 'carried by unit ' .. holder.id
    end
    if item.flags.in_job then
        for _, job in ipairs(iterate_jobs()) do
            for i = 0, #job.items - 1 do
                if job.items[i].item and job.items[i].item.id == id then out.job_id = job.id end
            end
        end
        why[#why + 1] = 'reserved by ' .. (out.job_id and ('job ' .. out.job_id) or 'a job')
    end
    out.why = why
    return out
end

local function explain_building(id)
    local b = df.building.find(id)
    if not b then return nil, 'no building with id ' .. id end
    local out = { id = id, type = tostring(df.building_type[b:getType()]) }
    out.built = b:getBuildStage() >= b:getMaxBuildStage()
    local why = {}
    if not out.built then
        why[#why + 1] = 'not built yet'
        if out.type == 'Workshop' then
            local labors = util.workshop_builder_labors(tostring(df.workshop_type[b:getSubtype()]))
            if labors then
                out.builder_labors = labors
                out.builders = {}
                for _, u in ipairs(dfhack.units.getCitizens()) do
                    for _, l in ipairs(labors) do
                        if dfhack.units.isAdult(u) and u.status.labors[df.unit_labor[l]] then
                            out.builders[#out.builders + 1] = u.id
                            break
                        end
                    end
                end
                if #out.builders == 0 then
                    why[#why + 1] = 'nobody has a builder labor: ' .. table.concat(labors, ' or ')
                end
            end
        end
    end
    out.jobs = {}
    local total = 0
    for _, job in ipairs(iterate_jobs()) do
        local holder = dfhack.job.getHolder(job)
        if holder and holder.id == id then
            total = total + 1
            if total <= 3 then
                local e = explain_job(job)
                out.jobs[#out.jobs + 1] = { id = e.id, name = e.name, worker_id = e.worker_id, why = e.why }
            end
        end
    end
    out.job_count = total
    if total == 0 and (out.type == 'Workshop' or out.type == 'Furnace' or not out.built) then
        why[#why + 1] = out.built and 'idle: no jobs queued' or 'no construction job: remove and place it again'
    end
    out.why = why
    return out
end

-- Why is this job, item or building not getting anywhere?
M["jobs.explain"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local given = {}
    for _, k in ipairs({ 'id', 'item_id', 'building_id' }) do
        if args[k] ~= nil then given[#given + 1] = k end
    end
    if #given ~= 1 then return nil, 'give exactly one of id (a job), item_id or building_id' end
    local key = given[1]
    local id, e = util.integer(args[key], key, { min = 0 })
    if not id then return nil, e end
    if key == 'item_id' then return explain_item(id) end
    if key == 'building_id' then return explain_building(id) end
    local job = find_job(id)
    if not job then return nil, 'no job with id ' .. id .. ' (it may have finished or been cancelled)' end
    return explain_job(job)
end

-- Manager work orders ------------------------------------------------------
-- A manager order in readable form. It runs only once the manager has validated it
-- and its conditions make it active; `state` says which of those it is waiting on.
local function order_brief(o)
    local cap = nil
    pcall(function() cap = df.job_type.attrs[o.job_type].caption end)
    local status_flags = {}
    if o.status then
        for k, v in pairs(o.status) do
            if v == true then status_flags[#status_flags + 1] = tostring(k) end
        end
        table.sort(status_flags)
    end
    local display_name = nil
    pcall(function() display_name = util.utf8(tostring(dfhack.job.getManagerOrderName(o) or '')) end)
    local conditions = {}
    pcall(function()
        for i = 0, #o.item_conditions - 1 do
            local c = o.item_conditions[i]
            local flags = {}
            for _, key in ipairs({ 'flags1', 'flags2', 'flags3' }) do
                local ft = c[key]
                if ft then
                    for k, v in pairs(ft) do
                        if v == true then flags[#flags + 1] = tostring(k) end
                    end
                end
            end
            table.sort(flags)
            conditions[#conditions + 1] = {
                condition = tostring(df.logic_condition_type[c.compare_type] or c.compare_type),
                value = c.compare_val,
                item_type = (c.item_type and c.item_type ~= -1) and tostring(df.item_type[c.item_type]) or nil,
                flags = #flags > 0 and flags or nil,
                mat_type = (c.mat_type and c.mat_type ~= -1) and c.mat_type or nil,
                mat_index = (c.mat_index and c.mat_index ~= -1) and c.mat_index or nil,
            }
        end
    end)
    local state
    if not o.status.validated then
        state = 'waiting for the manager to approve it (takes some days; nobles.manager_status)'
    elseif not o.status.active then
        state = 'approved, not running: its condition is not met, or it has had its turn for now'
    else
        state = 'running'
    end

    return {
        state = state,
        status_flags = status_flags,
        display_name = (display_name and display_name ~= '') and display_name or nil,
        item_conditions = #conditions > 0 and conditions or nil,
        id = o.id,
        job_type = o.job_type,
        job = tostring(df.job_type[o.job_type]),
        name = cap and util.utf8(cap) or tostring(df.job_type[o.job_type]),
        amount_total = o.amount_total,
        amount_left = o.amount_left,
        frequency = tostring(df.workquota_frequency_type[o.frequency]),
        workshop_id = o.workshop_id ~= -1 and o.workshop_id or nil,
        item_type = o.item_type ~= -1 and tostring(df.item_type[o.item_type]) or nil,
        mat_type = o.mat_type ~= -1 and o.mat_type or nil,
        mat_index = o.mat_index ~= -1 and o.mat_index or nil,
    }
end

M["workorder.list"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local all = df.global.world.manager_orders.all
    local out = {}
    for i = 0, #all - 1 do
        if all[i] then
            local b = order_brief(all[i])
            b.index = i
            out[#out + 1] = b
        end
    end
    return { count = #out, orders = out }
end

local ORDER_KEYS = { job = true, amount_total = true, amount_left = true, frequency = true,
    item_conditions = true, order_conditions = true, material_category = true, material = true,
    item_category = true, item_type = true, item_subtype = true, reaction = true, workshop_id = true,
    max_workshops = true, meal_ingredients = true, art = true, hist_figure = true }

-- Add a manager order. DFHack's `workorder` script does the creating from a JSON
-- description; this checks that description first, because the script accepts
-- mistakes silently (unknown keys, an order with no material), and checks the
-- result afterwards.
M["workorder.add"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local order = args.order
    if order ~= nil then
        for k in pairs(args) do
            if k ~= 'order' then return nil, ('give %s inside order, or leave out order'):format(k) end
        end
    end
    if order == nil then
        order = {}
        for k, v in pairs(args) do
            if k ~= 'order' then order[k] = v end
        end
    end
    if type(order) ~= 'table' then return nil, 'order must be an object' end
    if order.count ~= nil then   -- what workshop.add_job calls it
        if order.amount_total ~= nil then return nil, 'give amount_total or count, not both' end
        order.amount_total, order.count = order.count, nil
    end
    -- the script skips keys it does not know, so a misspelt one would order one
    for k in pairs(order) do
        if not ORDER_KEYS[k] then
            return nil, ('unknown order argument: %s (takes: %s)'):format(tostring(k),
                table.concat(util.sorted_keys(ORDER_KEYS), ', '))
        end
    end
    if type(order.job) ~= 'string' then return nil, 'order.job must be a job type name (e.g. ConstructTable, MakeBarrel, PrepareMeal)' end
    if df.job_type[order.job] == nil then
        return nil, 'unknown job type: ' .. order.job .. '. Armor and weapons are ordered by group with item_subtype, e.g. job=MakeArmor item_subtype=ITEM_ARMOR_BREASTPLATE; '
            .. 'the groups are MakeArmor, MakeHelm, MakeGloves, MakePants, MakeShoes, MakeShield, MakeWeapon'
    end
    if order.amount_total == nil and order.job ~= 'MilkCreature' and order.job ~= 'ShearCreature' then
        order.amount_total = 1
    end
    -- The workorder script expects material_category/item_category as arrays of
    -- flag names. Also accept the map form (e.g. {wood=true}) and normalize it.
    local function normalize_flag_list(value, field)
        if value == nil then return nil end
        if type(value) == 'string' then return { value } end
        if type(value) ~= 'table' then
            return nil, field .. ' must be an array/map of flag names'
        end
        if #value > 0 then
            local out = {}
            for _, v in ipairs(value) do out[#out + 1] = tostring(v) end
            return out
        end
        local out = {}
        for k, v in pairs(value) do
            if v == true then out[#out + 1] = tostring(k) end
        end
        table.sort(out)
        return out
    end
    for _, field in ipairs({ 'material_category', 'item_category' }) do
        local norm, err = normalize_flag_list(order[field], field)
        if err then return nil, err end
        if norm then order[field] = norm end
    end
    -- Normalize/validate conditional order item_conditions. Example:
    --   item_conditions = {{condition="LessThan", value=20, item_type="DRINK"}}
    --   item_conditions = {{condition="LessThan", value=2, item_type="BARREL", flags={"empty"}}}
    if order.item_conditions ~= nil then
        if type(order.item_conditions) ~= 'table' then
            return nil, 'item_conditions must be an array of condition objects'
        end
        for idx, cond in ipairs(order.item_conditions) do
            if type(cond) ~= 'table' then
                return nil, ('item_conditions[%d] must be an object'):format(idx)
            end
            local cname = cond.condition
            if type(cname) == 'string' then
                -- accept case-insensitively and map to the enum name
                for _, key in ipairs({ 'AtLeast', 'AtMost', 'GreaterThan', 'LessThan', 'Exactly', 'Not' }) do
                    if cname:lower() == key:lower() then cname = key; break end
                end
            end
            if cname == nil or df.logic_condition_type[cname] == nil then
                return nil, ('item_conditions[%d].condition must be one of: AtLeast, AtMost, GreaterThan, LessThan, Exactly, Not'):format(idx)
            end
            cond.condition = cname
            local val = tonumber(cond.value)
            if not val or val ~= math.floor(val) or val < 0 then
                return nil, ('item_conditions[%d].value must be a non-negative integer'):format(idx)
            end
            cond.value = val
            if cond.flags ~= nil then
                local norm, err = normalize_flag_list(cond.flags, ('item_conditions[%d].flags'):format(idx))
                if err then return nil, err end
                cond.flags = norm
            end
            if cond.item_type ~= nil and df.item_type[cond.item_type] == nil and tonumber(cond.item_type) == nil then
                return nil, ('item_conditions[%d].item_type is not a known item type: %s'):format(idx, tostring(cond.item_type))
            end
        end
    end
    -- Allow callers to pass numeric mat_type/mat_index; the script wants a
    -- material token string such as "WOOD" or "LARCH_WOOD".
    if order.material == nil and (order.mat_type ~= nil or order.mat_index ~= nil) then
        local mt = tonumber(order.mat_type) or -1
        local mi = tonumber(order.mat_index) or -1
        local mok, mat = pcall(dfhack.matinfo.decode, mt, mi)
        if mok and mat then
            local tok = nil
            pcall(function() tok = mat:getToken() end)
            if tok then order.material = tok end
        end
        order.mat_type, order.mat_index = nil, nil
    end
    -- The script writes hist_figure to a field this game version moved into
    -- specdata, and fails; set it on the order ourselves afterwards.
    local engrave = order.hist_figure
    order.hist_figure = nil
    if engrave ~= nil and not df.historical_figure.find(tonumber(engrave) or -1) then
        return nil, 'no historical figure ' .. tostring(engrave)
    end
    -- Encode a copy without our own wrapper fields.
    local payload = util.json.encode(order)
    local all = df.global.world.manager_orders.all
    local before = #all
    local ok, out = pcall(dfhack.run_command_silent, 'workorder', payload)
    if not ok then
        dfhack.printerr('workorder error: ' .. tostring(out))
    end
    local after = df.global.world.manager_orders.all
    if #after <= before then
        return nil, 'workorder was not created: ' .. util.utf8(tostring(out or 'unknown error'))
    end
    local created = after[#after - 1]
    if created and engrave ~= nil then
        created.specdata.hist_figure_id = tonumber(engrave)
        order.hist_figure = engrave
    end
    local brief = created and order_brief(created) or nil
    -- Catch malformed orders (e.g. "Make unknown material table" when a
    -- generic construct job lacks a material_category/material).
    if brief and brief.display_name and brief.display_name:lower():find('unknown material', 1, true) then
        after:erase(#after - 1)
        pcall(function() created:delete() end)
        return nil, 'refusing malformed manager order: "' .. brief.display_name
            .. '" (specify material_category, e.g. material_category=["wood"], or material="WOOD")'
    end
    return { requested = order, created = brief, order_count = #after, script_output = util.utf8(tostring(out or '')) }
end

-- Repeating orders the manager can be left to run.
-- does the fort hold anything of this item type that can be brewed?
local function can_brew(kind)
    for _, it in ipairs(df.global.world.items.other.IN_PLAY) do
        if it:getType() == kind and not (it.flags.forbid or it.flags.trader or it.flags.removed) then
            local mat = dfhack.matinfo.decode(it)
            if mat then
                for _, id in ipairs(mat.material.reaction_product.id) do
                    if id.value == 'DRINK_MAT' then return true end
                end
            end
        end
    end
    return false
end

local function when(condition, value, fields)
    fields.condition, fields.value = condition, value
    return fields
end

-- leave this much stone for building
local SPARE_STONE = 10

-- Each entry: the workshop it needs, and the order as workorder.add takes it.
local SETS = {
    exports = function(pop, shops)
        local stone = when('AtLeast', SPARE_STONE, { item_type = 'BOULDER', flags = { 'non_economic', 'hard' } })
        local n = shops.Craftsdwarfs or 0
        return {
            { label = 'rock crafts', shop = 'Craftsdwarfs',
              order = { job = 'MakeCrafts', material = 'INORGANIC', amount_total = 3 * n, item_conditions = { stone } } },
            { label = 'rock mugs', shop = 'Craftsdwarfs',
              order = { job = 'MakeGoblet', material = 'INORGANIC', amount_total = n, item_conditions = { stone } } },
        }
    end,
    basics = function(pop, shops)
        local stone = when('AtLeast', SPARE_STONE, { item_type = 'BOULDER', flags = { 'non_economic', 'hard' } })
        local spare = math.max(2, math.ceil(pop / 10))
        local rows = {}
        local function add(label, shop, order) rows[#rows + 1] = { label = label, shop = shop, order = order } end
        local function brew(label, kind, reaction)
            if can_brew(kind) then
                add(label, 'Still', { job = 'CustomReaction', reaction = reaction,
                    amount_total = math.max(1, math.ceil(pop / 25)),
                    item_conditions = { when('AtMost', 10 * pop, { item_type = 'DRINK' }) } })
            else
                add(label, 'Still', nil)
            end
        end
        brew('drink from plants', df.item_type.PLANT, 'BREW_DRINK_FROM_PLANT')
        brew('drink from fruit', df.item_type.PLANT_GROWTH, 'BREW_DRINK_FROM_PLANT_GROWTH')
        add('stone pots', 'Craftsdwarfs', { job = 'MakeTool', item_subtype = 'ITEM_TOOL_LARGE_POT', material = 'INORGANIC',
            amount_total = 2, item_conditions = { when('AtMost', spare, { flags = { 'empty', 'food_storage' } }), stone } })
        add('beds', 'Carpenters', { job = 'ConstructBed', material_category = { 'wood' }, amount_total = 2,
            item_conditions = { when('AtMost', spare, { item_type = 'BED' }) } })
        add('doors', 'Masons', { job = 'ConstructDoor', material = 'INORGANIC', amount_total = 2,
            item_conditions = { when('AtMost', spare, { item_type = 'DOOR' }), stone } })
        add('chests', 'Masons', { job = 'ConstructChest', material = 'INORGANIC', amount_total = 2,
            item_conditions = { when('AtMost', spare, { item_type = 'BOX' }), stone } })
        add('charcoal', 'WoodFurnace', { job = 'MakeCharcoal', amount_total = 2,
            item_conditions = { when('AtMost', 10, { item_type = 'BAR', material = 'COAL:CHARCOAL' }),
                when('AtLeast', 20, { item_type = 'WOOD' }) } })
        add('soap', 'SOAP_MAKER', { job = 'CustomReaction', reaction = 'MAKE_SOAP_FROM_TALLOW', amount_total = 1,
            item_conditions = { when('AtMost', spare, { item_type = 'BAR', flags = { 'soap' } }) } })
        -- plant cloth, silk and yarn (wool) are separate orders, each waiting for its own
        for _, c in ipairs({ { 'shirts', 'MakeArmor', 'ITEM_ARMOR_SHIRT', 'ARMOR' },
            { 'trousers', 'MakePants', 'ITEM_PANTS_PANTS', 'PANTS' }, { 'shoes', 'MakeShoes', 'ITEM_SHOES_SHOES', 'SHOES' } }) do
            for _, m in ipairs({ { '', 'cloth', 'plant' }, { 'silk ', 'silk', 'silk' }, { 'yarn ', 'yarn', 'yarn' } }) do
                add(m[1] .. c[1], 'Clothiers', { job = c[2], item_subtype = c[3], material_category = { m[2] },
                    amount_total = 2, item_conditions = { when('AtMost', spare, { item_type = c[4], item_subtype = c[3] }),
                        when('AtLeast', 3, { item_type = 'CLOTH', flags = { m[3] } }) } })
            end
        end
        return rows
    end,
}

local function same_order(o, want)
    if o.job_type ~= df.job_type[want.job] or o.frequency ~= df.workquota_frequency_type.Daily then return false end
    if want.reaction and o.reaction_name ~= want.reaction then return false end
    if want.material == 'INORGANIC' and not (o.mat_type == 0 and o.mat_index == -1) then return false end
    if want.material_category and not o.material_category[want.material_category[1]] then return false end
    if want.item_subtype then
        local def = dfhack.items.getSubtypeDef(df.job_type.attrs[o.job_type].item, o.item_subtype)
        if not def then def = dfhack.items.getSubtypeDef(df.item_type.TOOL, o.item_subtype) end
        if not def or def.id ~= want.item_subtype then return false end
    end
    return true
end

M["workorder.apply_set"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local set = SETS[tostring(args.name)]
    if not set then return nil, 'name must be one of: ' .. table.concat(util.sorted_keys(SETS), ', ') end
    local citizens = dfhack.units.getCitizens()
    local pop = #citizens
    if args.population ~= nil then
        local e
        pop, e = util.integer(args.population, 'population', { min = 1, max = 500 })
        if not pop then return nil, e end
    end
    local shops = util.shop_counts()
    local all = df.global.world.manager_orders.all
    local rows, skipped = {}, {}
    for _, want in ipairs(set(pop, shops)) do
        local order = want.order
        if not shops[want.shop] then
            skipped[#skipped + 1] = want.label .. ': no finished ' .. want.shop
        elseif not order then
            skipped[#skipped + 1] = want.label .. ': nothing in the fort to brew'
        else
            order.frequency = 'Daily'
            local found
            for _, o in ipairs(all) do
                if same_order(o, order) then found = o break end
            end
            local row = { job = want.label, amount = order.amount_total }
            if found then
                row.id, row.change = found.id, 'already there'
                if found.amount_total ~= order.amount_total then
                    row.change = 'was ' .. found.amount_total
                    found.amount_total, found.amount_left = order.amount_total, order.amount_total
                end
                -- the limits grow with the population
                for i, c in ipairs(order.item_conditions) do
                    local have = found.item_conditions[i - 1]
                    if have and have.compare_val ~= c.value then
                        have.compare_val = c.value
                        row.change = 'limits updated'
                    end
                end
            else
                local made, e = M["workorder.add"]({ order = order }, ctx)
                if made then
                    row.id, row.change = made.created.id, 'added'
                else
                    skipped[#skipped + 1] = want.label .. ': ' .. tostring(e)
                end
            end
            if row.id then rows[#rows + 1] = row end
        end
    end
    if #rows == 0 then
        return nil, 'no orders set up: ' .. table.concat(skipped, '; ')
    end
    if args.name == 'basics' then
        skipped[#skipped + 1] = 'meals: an order cannot spare seeds and brewing plants, so queue them by hand'
    end
    if not dfhack.units.getUnitByNobleRole('manager') then
        ctx.warn('there is no manager, so these will not run: nobles.assign position=MANAGER unit_id=UNIT')
    end
    return { set = args.name, population = pop, orders = rows, skipped = skipped }
end

M["workorder.cancel"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local all = df.global.world.manager_orders.all
    local every, ae = util.bool_arg(args.all, 'all', false)
    if every == nil then return nil, ae end
    if every then
        if args.id ~= nil then return nil, 'give id or all=true, not both' end
        local n = #all
        all:resize(0)
        return { removed = n, remaining = #all }
    end
    if args.id == nil then
        return nil, 'id is required (use workorder.list to find order ids, or all=true to remove every order)'
    end
    local target_id, errf = util.integer(args.id, 'id', { min = 0 })
    if not target_id then return nil, errf end
    local idx = nil
    for i = 0, #all - 1 do
        if all[i] and all[i].id == target_id then idx = i; break end
    end
    if idx == nil then return nil, 'no manager order with id ' .. target_id end
    local brief = order_brief(all[idx])
    all:erase(idx)
    if brief and target_id then
        -- deleting the struct is optional; the vector erase removes it from play
    end
    local still = false
    for i = 0, #all - 1 do
        if all[i] and all[i].id == brief.id then still = true end
    end
    return { cancelled = not still, order = brief, remaining = #all }
end

M._meta = {
    ["jobs.list"] = { read = true, description = "List current jobs with worker, building, suspend state", params = { "worker_id", "building_id", "type", "manager_only", "limit", "suspended_only" } },
    ["jobs.detail"] = { read = true, description = "Job detail and required items", params = { "id" } },
    ["jobs.explain"] = { read = true, description = "Say why something is not happening: a job (id), an item (item_id) or a building (building_id). Returns why[] plus usable/blocked counts for unclaimed job materials (material match is approximate)", params = { "id", "item_id", "building_id" } },
    ["jobs.cancel"] = { read = false, description = "Cancel a job (player-equivalent)", params = { "id" } },
    ["jobs.suspend"] = { read = false, description = "Suspend or unsuspend a job", params = { "id", "suspended" } },
    ["workorder.list"] = { read = true, description = "List manager work orders" },
    ["workorder.add"] = { open_args = true, read = false, description = "Add a manager work order (wraps DFHack workorder script); requires manager noble in game for orders to run. Generic construct jobs require material_category (e.g. [\"wood\"]) or material token; rejects malformed 'unknown material' orders. Supports frequency (OneTime/Daily/Monthly/Seasonally/Yearly) and conditional item_conditions, e.g. [{condition='LessThan',value=20,item_type='DRINK'}] or [{condition='LessThan',value=2,item_type='BARREL',flags=['empty']}]", params = { "order", "job", "amount_total", "frequency", "item_conditions", "material_category", "material", "item_type", "item_subtype", "reaction", "workshop_id" } },
    ["workorder.apply_set"] = { read = false, description = "Set up standing manager orders for the workshops the fort has. name=basics: drink, pots, beds, doors, chests, charcoal, soap, clothes, sized to the population; name=exports: daily rock crafts and mugs. Safe to run again", params = { "name", "population" } },
    ["workorder.cancel"] = { read = false, description = "Cancel a manager work order by id, or every order with all=true", params = { "id", "all" } },
}

return M
