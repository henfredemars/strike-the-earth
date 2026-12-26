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

-- Manager work orders ------------------------------------------------------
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
    return {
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

M["workorder.add"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local order = args.order
    if order == nil then
        order = {}
        for k, v in pairs(args) do
            if k ~= 'order' then order[k] = v end
        end
    end
    if type(order) ~= 'table' then return nil, 'order must be an object' end
    if type(order.job) ~= 'string' then return nil, 'order.job must be a job type name (e.g. ConstructTable, MakeBarrel, PrepareMeal)' end
    if df.job_type[order.job] == nil then
        return nil, 'unknown job type: ' .. order.job .. ' (use workorder --listtypes in the container for names)'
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
    ["jobs.list"] = { read = true, description = "List current jobs with worker, building, suspend state", params = { "worker_id", "building_id", "type", "manager_only", "limit" } },
    ["jobs.detail"] = { read = true, description = "Job detail and required items", params = { "id" } },
    ["jobs.cancel"] = { read = false, description = "Cancel a job (player-equivalent)", params = { "id" } },
    ["jobs.suspend"] = { read = false, description = "Suspend or unsuspend a job", params = { "id", "suspended" } },
    ["workorder.list"] = { read = true, description = "List manager work orders" },
    ["workorder.add"] = { read = false, description = "Add a manager work order (wraps DFHack workorder script); requires manager noble in game for orders to run. Generic construct jobs require material_category (e.g. [\"wood\"]) or material token; rejects malformed 'unknown material' orders. Supports frequency (OneTime/Daily/Monthly/Seasonally/Yearly) and conditional item_conditions, e.g. [{condition='LessThan',value=20,item_type='DRINK'}] or [{condition='LessThan',value=2,item_type='BARREL',flags=['empty']}]", params = { "order", "job", "amount_total", "frequency", "item_conditions", "material_category", "material", "item_type", "item_subtype", "reaction", "workshop_id" } },
    ["workorder.cancel"] = { read = false, description = "Cancel a manager work order by id, or every order with all=true", params = { "id", "all" } },
}

return M
