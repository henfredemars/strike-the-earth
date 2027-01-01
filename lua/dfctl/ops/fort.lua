-- Composite fort telemetry: one read-only call for seasonal vitals audits.
local util = require('dfctl.util')
local M = {}

local STRESS_NAMES = { 'Miserable', 'Unhappy', 'Displeased', 'Content', 'Pleased', 'Happy', 'Ecstatic' }
local STATE_PATH = '/opt/df-run/fort-vitals-state.json'

local function stack_qty(item)
    local ok, n = pcall(function() return item.stack_size end)
    if ok and type(n) == 'number' and n > 0 then return n end
    return 1
end

local function is_revealed(item)
    local x, y, z = dfhack.items.getPosition(item)
    if not x then return false end
    local flags = dfhack.maps.getTileFlags(x, y, z)
    return flags ~= nil and not flags.hidden
end

-- Whether a plant or growth can be eaten, and whether it can be brewed.
local function plant_uses(item)
    local mi = dfhack.matinfo.decode(item)
    if not mi then return false, false end
    local flags, brew = mi.material.flags, false
    for _, id in ipairs(mi.material.reaction_product.id) do
        if id.value == 'DRINK_MAT' then brew = true end
    end
    return flags.EDIBLE_RAW or flags.EDIBLE_COOKED, brew
end

local function need_focus(nd)
    local ok, v = pcall(function() return nd.focus_level end)
    if ok and type(v) == 'number' then return v end
    return 0
end

local function need_name(nd)
    local ok, n = pcall(function() return df.need_type[nd.id] end)
    if ok and type(n) == 'string' then return n end
    return tostring(nd.id or '?')
end

local function unit_needs(u)
    local out = {}
    pcall(function()
        local soul = u.status and u.status.current_soul
        local pers = soul and soul.personality
        if not pers then return end
        for i = 0, #pers.needs - 1 do
            local nd = pers.needs[i]
            if nd then
                out[#out + 1] = { name = need_name(nd), focus = need_focus(nd), need_level = nd.need_level }
            end
        end
    end)
    return out
end

local function date_now()
    local ok, y, m, d = pcall(function()
        return dfhack.world.ReadCurrentYear(), dfhack.world.ReadCurrentMonth(), dfhack.world.ReadCurrentDay()
    end)
    if ok then return { year = y, month = m, day = d } end
    return nil
end

local CARAVAN_STATES = { [0] = 'None', [1] = 'Approaching', [2] = 'AtDepot', [3] = 'Leaving', [4] = 'Stuck' }

local function entity_name(id)
    if not id or id < 0 then return nil end
    local ok, nm = pcall(function()
        local e = df.historical_entity.find(id)
        if not e then return nil end
        local s = nil
        pcall(function() s = dfhack.translation.translateName(e.name) end)
        if not s or s == '' then pcall(function() s = e.name and util.translate_name(e.name) end) end
        return s
    end)
    if ok and nm and nm ~= '' then return nm end
    return nil
end

local TRADE_GOODS = { 'RING', 'AMULET', 'CROWN', 'BRACELET', 'EARRING', 'FIGURINE',
    'TOY', 'INSTRUMENT', 'GOBLET', 'SCEPTER' }
local IS_TRADE_GOOD = {}
for _, t in ipairs(TRADE_GOODS) do IS_TRADE_GOOD[t] = true end

local SEASONS = { 'spring', 'summer', 'autumn', 'winter' }
local SEASON_TICKS, YEAR_TICKS = 100800, 403200
local WAVE_GAP = 8400   -- arrivals within a week of each other are one wave

-- Made here since the season began. Item age counts in steps of 10 ticks.
local function made_this_season(it)
    local ok, v = pcall(function()
        return it.maker >= 0 and not it.flags.foreign
            and it.age * 10 <= df.global.cur_year_tick % SEASON_TICKS
    end)
    return ok and v == true
end

local function for_sale(it)
    local f = it.flags
    return not (f.owned or f.in_building or f.artifact)
end

-- Everything that can stall trading, gathered in one pass: the depot and whether
-- wagons can reach it, the broker and what keeps them busy, the jobs calling the
-- broker over, and the caravans. Its `warnings` join fort.vitals' own.
local function trade_telemetry(citizens)
    local trade = {
        depots = {}, depot_count = 0, wagons_accessible = nil,
        trader_requested = false,
        trade_at_depot_jobs = {}, trade_at_depot_unassigned = 0,
        broker = nil, caravans = {}, warnings = {},
    }
    local function iterate_jobs()
        local out = {}
        pcall(function()
            local node = df.global.world.jobs.list.next
            while node do
                if node.item then out[#out + 1] = node.item end
                node = node.next
            end
        end)
        return out
    end
    local jobs = iterate_jobs()
    pcall(function()
        local all = df.global.world.buildings.all
        for i = 0, #all - 1 do
            local b = all[i]
            if b and df.building_type[b:getType()] == 'TradeDepot' then
                local d = {
                    id = b.id,
                    pos = { x = b.x1, y = b.y1, z = b.z },
                    trader_requested = false, anyone_can_trade = false,
                }
                pcall(function()
                    d.trader_requested = b.trade_flags.trader_requested == true
                    d.anyone_can_trade = b.trade_flags.anyone_can_trade == true
                end)
                if d.trader_requested then trade.trader_requested = true end
                trade.depots[#trade.depots + 1] = d
            end
        end
    end)
    trade.depot_count = #trade.depots
    -- Ask for the path as it is now: a depot's own `accessible` flag goes stale
    -- (still false after every bridge is back down).
    if trade.depot_count > 0 then
        pcall(function()
            trade.wagons_accessible = require('plugins.pathable').getDepotAccessibleByWagons(true) and true or false
        end)
    end

    -- Broker is the citizen holding the BROKER entity position assignment.
    local broker_u = nil
    pcall(function()
        local gid = df.global.plotinfo.group_id
        local e = gid and gid >= 0 and df.historical_entity.find(gid) or nil
        if not e then return end
        local defs_by_id = {}
        for i = 0, #e.positions.own - 1 do
            local d = e.positions.own[i]
            if d then defs_by_id[d.id] = d end
        end
        for i = 0, #e.positions.assignments - 1 do
            local a = e.positions.assignments[i]
            if a and a.histfig ~= -1 then
                local d = defs_by_id[a.position_id]
                local code = d and tostring(d.code) or ''
                if code:upper():find('BROKER', 1, true) then
                    for _, u in ipairs(citizens) do
                        local ok, nem = pcall(dfhack.units.getNemesis, u)
                        if ok and nem and nem.figure and nem.figure.id == a.histfig then
                            broker_u = u
                            break
                        end
                    end
                    if broker_u then return end
                end
            end
        end
    end)

    -- The call to the depot is an ordinary job. One with no worker means nobody has
    -- taken it up; the broker working on something else is why.
    local broker_job = nil
    for _, j in ipairs(jobs) do
        if j.job_type == df.job_type.TradeAtDepot then
            local worker = nil
            pcall(function() worker = dfhack.job.getWorker(j) end)
            local entry = {
                id = j.id,
                worker_id = worker and worker.id or nil,
                worker_name = worker and util.unit_name(worker) or nil,
                working = (function() local v = false; pcall(function() v = j.flags.working == true end); return v end)(),
                suspended = (function() local v = false; pcall(function() v = j.flags.suspend == true end); return v end)(),
            }
            if not worker then trade.trade_at_depot_unassigned = trade.trade_at_depot_unassigned + 1 end
            trade.trade_at_depot_jobs[#trade.trade_at_depot_jobs + 1] = entry
        end
        if broker_u then
            local worker = nil
            pcall(function() worker = dfhack.job.getWorker(j) end)
            if worker and worker.id == broker_u.id then
                local cap = nil
                pcall(function() cap = df.job_type.attrs[j.job_type].caption end)
                broker_job = broker_job or {
                    id = j.id,
                    type = tostring(df.job_type[j.job_type]),
                    name = cap and util.utf8(cap) or tostring(df.job_type[j.job_type]),
                }
            end
        end
    end
    if broker_u then
        trade.broker = {
            assigned = true,
            unit_id = broker_u.id,
            name = util.unit_name(broker_u),
            busy = broker_job ~= nil,
            job_id = broker_job and broker_job.id or nil,
            job_type = broker_job and broker_job.type or nil,
            job_name = broker_job and broker_job.name or nil,
        }
    else
        trade.broker = { assigned = false }
    end

    pcall(function()
        local cvs = df.global.plotinfo.caravans
        if not cvs then return end
        for i = 0, #cvs - 1 do
            local c = cvs[i]
            if c then
                local st = tonumber(c.trade_state)
                trade.caravans[#trade.caravans + 1] = {
                    index = i,
                    state = CARAVAN_STATES[st] or tostring(c.trade_state),
                    time_remaining = c.time_remaining,
                    entity_id = c.entity,
                    entity_name = entity_name(c.entity),
                    sold_value = c.export_value_total,
                    mood = c.mood,
                }
            end
        end
    end)

    if trade.trader_requested then
        if #trade.trade_at_depot_jobs == 0 then
            trade.warnings[#trade.warnings + 1] = 'trade depot requested a broker but no TradeAtDepot job exists'
        end
        if not trade.broker or trade.broker.assigned == false then
            trade.warnings[#trade.warnings + 1] = 'trade depot requested a broker but no broker noble is assigned'
        end
        if trade.broker and trade.broker.busy and #trade.trade_at_depot_jobs == 0 then
            trade.warnings[#trade.warnings + 1] = ('broker %s is busy (%s) and no TradeAtDepot job is queued'):format(
                tostring(trade.broker.name or '?'), tostring(trade.broker.job_name or trade.broker.job_type or '?'))
        end
    end
    return trade
end

-- One call that answers "how is the fort doing?". It runs in this order, each part
-- filling a table that goes into the reply:
--   1. citizens: stress, unmet needs, idleness
--   2. items: food, drink, materials and goods for sale
--   3. buildings: beds and rooms, workshops, farms, bridges and levers
--   4. jobs, and which labors anyone actually has enabled
--   5. warnings drawn from the above (silent stalls the screens don't announce)
--   6. defence and trade
--   7. history kept between calls: peak population, the missing, arrivals, seasons
-- Fields read inside pcall() are ones that have moved between game versions, or
-- that not every building or item has.
M["fort.vitals"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local fort = util.fort_name()
    local world = util.world_name()
    local date = date_now()

    local citizens = dfhack.units.getCitizens()
    local pop = #citizens
    -- DFHack counts residents with the citizens; the game lets them do much less
    local residents = 0
    for _, u in ipairs(citizens) do
        if dfhack.units.isResident(u) then residents = residents + 1 end
    end
    -- Stress categories run 0 (worst, "Miserable") to 6, matching STRESS_NAMES; the
    -- raw stress number is higher for unhappier dwarves. A need with negative focus is
    -- unmet, and the more negative the more it hurts.
    local cats, stress_counts = {}, {}
    local worst, unmet = {}, {}
    local idle = 0
    local known_now, names_now = {}, {}
    for _, u in ipairs(citizens) do
        local name = util.unit_name(u) or ('unit ' .. tostring(u.id))
        known_now[tostring(u.id)] = true
        names_now[tostring(u.id)] = name
        local cat, stress = 3, 0
        pcall(function() cat = dfhack.units.getStressCategory(u) end)
        pcall(function() stress = u.status.current_soul.personality.stress end)
        if type(cat) ~= 'number' then cat = 3 end
        if type(stress) ~= 'number' then stress = 0 end
        cats[#cats + 1] = cat
        local cname = STRESS_NAMES[cat + 1] or tostring(cat)
        stress_counts[cname] = (stress_counts[cname] or 0) + 1
        local needs = unit_needs(u)
        local worst_needs = {}
        for _, n in ipairs(needs) do
            if n.focus < 0 then
                local agg = unmet[n.name] or { need = n.name, count = 0, total_focus = 0 }
                agg.count = agg.count + 1
                agg.total_focus = agg.total_focus + n.focus
                unmet[n.name] = agg
                worst_needs[#worst_needs + 1] = n
            end
        end
        table.sort(worst_needs, function(a, b) return a.focus < b.focus end)
        local topn = {}
        for i = 1, math.min(2, #worst_needs) do
            topn[#topn + 1] = { need = worst_needs[i].name, focus = worst_needs[i].focus }
        end
        worst[#worst + 1] = {
            id = u.id, name = name, stress_category = cat,
            category = cname, stress = stress, top_unmet = topn,
        }
        local okj, avail = pcall(dfhack.units.isJobAvailable, u)
        if okj and avail then idle = idle + 1 end
    end
    -- The median says how the fort as a whole feels; the 10th percentile (p10) how its
    -- unhappiest tenth does, which the median hides.
    table.sort(cats)
    local median = nil
    if #cats > 0 then
        if #cats % 2 == 1 then median = cats[(#cats + 1) / 2]
        else median = (cats[#cats / 2] + cats[#cats / 2 + 1]) / 2 end
    end
    local p10 = nil
    if #cats > 0 then p10 = cats[math.max(1, math.floor((#cats - 1) * 0.1) + 1)] end
    table.sort(worst, function(a, b)
        if a.stress_category ~= b.stress_category then return a.stress_category < b.stress_category end
        return a.stress < b.stress
    end)
    local worst3 = {}
    for i = 1, math.min(3, #worst) do worst3[#worst3 + 1] = worst[i] end
    local unmet_list = {}
    for _, v in pairs(unmet) do unmet_list[#unmet_list + 1] = v end
    table.sort(unmet_list, function(a, b) return a.total_focus < b.total_focus end)
    while #unmet_list > 6 do unmet_list[#unmet_list] = nil end

    -- Local item/supply counts (in-play items only; avoids off-map artifacts).
    -- Trader-flagged caravan leftovers are excluded: they are not ours and
    -- previously inflated food/plant counts and fooled workshop preflight.
    -- "items" counts stacks; "units" counts what is in them (a stack of 25 drinks is
    -- one item, 25 units). Only IN_PLAY items are on the map at all.
    local items_by_type, empty_food_containers, empty_any = {}, 0, 0
    local free_logs = 0
    local growth_units, brewable_units = 0, 0
    local qty = {}
    local trader_items_excluded = 0
    local goods = { goods_count = 0, goods_value = 0, made_this_season = 0 }
    local want_qty = { DRINK = true, PLANT = true, SEEDS = true, MEAT = true, FISH_RAW = true, FISH = true, FOOD = true, CHEESE = true, EGG = true }
    local ok_items, vec = pcall(function() return df.global.world.items.other.IN_PLAY end)
    if ok_items and vec then
        for i = 0, #vec - 1 do
            local it = vec[i]
            if it then
                if util.is_trader_item(it) then
                    trader_items_excluded = trader_items_excluded + 1
                elseif is_revealed(it) then   -- the player hasn't seen the rest
                    local t = util.type_name(it)
                    items_by_type[t] = (items_by_type[t] or 0) + 1
                    if want_qty[t] then qty[t] = (qty[t] or 0) + stack_qty(it) end
                    if IS_TRADE_GOOD[t] and for_sale(it) then
                        goods.goods_count = goods.goods_count + 1
                        goods.goods_value = goods.goods_value + dfhack.items.getValue(it)
                        if made_this_season(it) then goods.made_this_season = goods.made_this_season + 1 end
                    end
                    if t == 'PLANT' or t == 'PLANT_GROWTH' then
                        local edible, brew = plant_uses(it)
                        if t == 'PLANT' then
                            if brew then brewable_units = brewable_units + stack_qty(it) end
                        else
                            if edible then growth_units = growth_units + stack_qty(it) end
                            if brew then brewable_units = brewable_units + stack_qty(it) end
                        end
                    end
                    if t == 'WOOD' then
                        -- Count logs/wood actually available for new work, not
                        -- permanent workshop materials (flag in_building) or
                        -- items reserved/forbidden.
                        local usable = true
                        pcall(function()
                            local f = it.flags
                            if f.in_building or f.in_job or f.forbid then usable = false end
                        end)
                        if usable then free_logs = free_logs + 1 end
                    end
                    if util.is_food_container(it) then
                        local empty = false
                        pcall(function()
                            local ci = dfhack.items.getContainedItems(it)
                            empty = (type(ci) == 'table' and #ci == 0)
                        end)
                        if empty then
                            empty_any = empty_any + 1
                            empty_food_containers = empty_food_containers + 1
                        end
                    end
                end
            end
        end
    end
    local supplies = {
        own_only = true,
        trader_items_excluded = trader_items_excluded,
        drinks_items = items_by_type.DRINK or 0,
        drinks_units = qty.DRINK or 0,
        plants_items = items_by_type.PLANT or 0,
        plants_units = qty.PLANT or 0,
        seeds_units = qty.SEEDS or 0,
        meat_units = (qty.MEAT or 0) + (qty.FISH_RAW or 0) + (qty.FISH or 0),
        meals_units = qty.FOOD or 0,
        food_units_total = (qty.PLANT or 0) + (qty.MEAT or 0) + (qty.FISH_RAW or 0)
            + (qty.FISH or 0) + (qty.FOOD or 0) + (qty.CHEESE or 0) + (qty.EGG or 0) + growth_units,
        brewable_units = brewable_units,
        empty_food_containers = empty_food_containers,
        empty_containers_any = empty_any,
        barrels = items_by_type.BARREL or 0,
        wood = items_by_type.WOOD or 0,
        free_logs = free_logs,
        boulders = items_by_type.BOULDER or 0,
        bars = items_by_type.BAR or 0,
        mechanisms = items_by_type.TRAPPARTS or 0,
        finished_goods = 0,
    }
    for _, t in ipairs(TRADE_GOODS) do supplies.finished_goods = supplies.finished_goods + (items_by_type[t] or 0) end
    for k, v in pairs(supplies) do
        if type(v) == 'number' and k ~= 'trader_items_excluded' then supplies[k] = util.approx(v) end
    end
    if not util.stocks_are_exact() then supplies.approximate, supplies.rounded_because = true, util.rounded_why() end
    goods.goods_count = util.approx(goods.goods_count)
    goods.made_this_season = util.approx(goods.made_this_season)
    supplies.drinks_per_citizen = (pop > 0) and util.round(supplies.drinks_items / pop, 2) or nil

    -- Buildings: beds, zones, defense.
    -- One pass over every building. A workshop or furnace counts once it has reached
    -- its final build stage; before that its only job is its own construction.
    local beds_built, beds_with_jobs, bedrooms, dormitories, barracks = 0, 0, 0, 0, 0
    local bridges, bridges_raised, levers, levers_linked = 0, 0, 0, 0
    local wood_furnaces, farm_plots, farm_plant_jobs = 0, 0, 0
    local dead_farms = {}
    local pending_workshops = {}
    local workshops = { built = 0, empty = 0 }
    local craft = { with_work = 0, without_work = {} }
    local okb, allb = pcall(function() return df.global.world.buildings.all end)
    if okb and allb then
        for i = 0, #allb - 1 do
            local b = allb[i]
            if b then
                local bt = df.building_type[b:getType()]
                if (bt == 'Workshop' or bt == 'Furnace') and b:getBuildStage() >= b:getMaxBuildStage() then
                    workshops.built = workshops.built + 1
                    if #b.jobs == 0 then workshops.empty = workshops.empty + 1 end
                    if bt == 'Workshop' and b:getSubtype() == df.workshop_type.Craftsdwarfs then
                        if #b.jobs > 0 then craft.with_work = craft.with_work + 1
                        else craft.without_work[#craft.without_work + 1] = b.id end
                    end
                end
                if bt == 'Bed' then
                    beds_built = beds_built + 1
                    if #b.jobs > 0 then beds_with_jobs = beds_with_jobs + 1 end
                elseif bt == 'Civzone' then
                    local ct = tostring(df.civzone_type[b:getSubtype()] or '')
                    if ct == 'Bedroom' then bedrooms = bedrooms + 1
                    elseif ct == 'Dormitory' then dormitories = dormitories + 1
                    elseif ct == 'Barracks' then barracks = barracks + 1 end
                elseif bt == 'Furnace' then
                    pcall(function()
                        if tostring(df.furnace_type[b:getSubtype()] or '') == 'WoodFurnace' then
                            wood_furnaces = wood_furnaces + 1
                        end
                    end)
                elseif bt == 'Workshop' then
                    pcall(function()
                        if #b.jobs > 0 then
                            local pending = false
                            for j = 0, #b.jobs - 1 do
                                local job = b.jobs[j]
                                if job and job.job_type == df.job_type.ConstructBuilding then
                                    pending = true
                                    break
                                end
                            end
                            if pending then
                                local st = tostring(df.workshop_type[b:getSubtype()] or '')
                                local req = util.workshop_builder_labors(st)
                                if req then
                                    pending_workshops[#pending_workshops + 1] = {
                                        building_id = b.id, workshop_type = st,
                                        required_labors = req,
                                    }
                                end
                            end
                        end
                    end)
                elseif bt == 'FarmPlot' then
                    farm_plots = farm_plots + 1
                    -- A farm plot holds one crop per season (plant_id[0..3], -1 for none). Which crops
                    -- can grow depends on the ground under it: soil or mud, above or below ground.
                    local site = util.farm_site(b.x1, b.y1, b.z, b.x2 - b.x1 + 1, b.y2 - b.y1 + 1)
                    local plants = df.global.world.raws.plants.all
                    local bad, order = {}, {}
                    for season = 0, 3 do
                        local index = b.plant_id[season]
                        if index >= 0 and not util.crop_grows(plants[index], site, season) then
                            if not bad[index] then bad[index], order[#order + 1] = {}, index end
                            table.insert(bad[index], util.SEASONS[season + 1]:lower())
                        end
                    end
                    -- a plot nobody set for this season lies idle without a word
                    local now = df.global.cur_season
                    local flooded = false   -- nothing to set on a plot under water
                    for x = b.x1, b.x2 do
                        for y = b.y1, b.y2 do
                            local f = dfhack.maps.getTileFlags(x, y, b.z)
                            if f and f.flow_size > 2 then flooded = true end
                        end
                    end
                    if flooded then bad, order = {}, {} end
                    if not flooded and b:getBuildStage() == b:getMaxBuildStage() and b.plant_id[now] < 0 then
                        for _, p in ipairs(plants) do
                            if util.crop_grows(p, site, now) then
                                dead_farms[#dead_farms + 1] = ('farm plot %d: no crop set for %s: build.farm_set_crop')
                                    :format(b.id, util.SEASONS[now + 1]:lower())
                                break
                            end
                        end
                    end
                    for _, index in ipairs(order) do
                        local plant = plants[index]
                        local why = util.crop_grows(plant, site) and 'out of season' or util.farm_advice(site)
                        dead_farms[#dead_farms + 1] = ('farm plot %d: %s will not be planted in %s (%s)')
                            :format(b.id, util.utf8(plant.name), table.concat(bad[index], ', '), why)
                    end
                    pcall(function()
                        for j = 0, #b.jobs - 1 do
                            local job = b.jobs[j]
                            if job and job.job_type == df.job_type.PlantSeeds then
                                farm_plant_jobs = farm_plant_jobs + 1
                            end
                        end
                    end)
                elseif bt == 'Bridge' then
                    bridges = bridges + 1
                    local raised = false
                    pcall(function() raised = b.gate_flags.raised == true end)
                    if raised then bridges_raised = bridges_raised + 1 end
                elseif bt == 'Trap' then
                    local tt = tostring(df.trap_type[b.trap_type] or '')
                    if tt == 'Lever' then
                        levers = levers + 1
                        local linked = false
                        pcall(function() linked = #b.linked_mechanisms > 0 end)
                        if linked then levers_linked = levers_linked + 1 end
                    end
                end
            end
        end
    end
    local beds = {
        -- residents need no bedroom, so the fort's beds are counted against citizens
        built = beds_built, jobs_pending = beds_with_jobs, civilians = pop - residents,
        shortfall = math.max(0, pop - residents - beds_built),
        private_bedrooms = bedrooms, dormitories = dormitories, barracks = barracks,
    }

    -- Jobs and idle.
    -- world.jobs.list is a linked list whose first node is an empty head, hence the
    -- walk starting at .next.
    local job_total, jobs_suspended, jobs_by_type = 0, 0, {}
    local okj2, jobs = pcall(function() return df.global.world.jobs.list end)
    if okj2 and jobs then
        local node = jobs.next
        while node do
            local j = node.item
            if j then
                job_total = job_total + 1
                local suspended = false
                pcall(function() suspended = j.flags.suspend == true end)
                if suspended then jobs_suspended = jobs_suspended + 1 end
                local name = nil
                pcall(function() name = df.job_type.attrs[j.job_type].caption end)
                name = name or tostring(df.job_type[j.job_type] or j.job_type)
                jobs_by_type[name] = (jobs_by_type[name] or 0) + 1
            end
            node = node.next
        end
    end
    local ops = {
        jobs_total = job_total, jobs_suspended = jobs_suspended, jobs_by_type = jobs_by_type,
        idle_citizens = idle, busy_citizens = math.max(0, pop - idle),
        workshops = workshops,
    }

    -- Key labor coverage and actionable warnings (catches silent stalls such as
    -- presets clearing BUILD_CONSTRUCTION or nobody enabled to burn wood).
    -- The labors whose absence stops work without any notice. Children don't work, so
    -- only adults count.
    local labor_names = { 'BUILD_CONSTRUCTION', 'BURN_WOOD', 'HAUL_ITEM', 'HAUL_FOOD',
        'HAUL_STONE', 'MINE', 'PLANT', 'COOK', 'BREWER', 'MASON', 'STONE_CRAFT' }
    local labor_coverage = {}
    for _, name in ipairs(labor_names) do labor_coverage[name] = 0 end
    for _, u in ipairs(citizens) do
        local adult = false
        pcall(function() adult = dfhack.units.isAdult(u) end)
        if adult then
            for _, name in ipairs(labor_names) do
                local lv = df.unit_labor[name]
                if lv and u.status.labors[lv] == true then
                    labor_coverage[name] = labor_coverage[name] + 1
                end
            end
        end
    end
    -- A workshop still to be built needs someone with its builder labor; count who
    -- could, so that "nobody" can be said out loud.
    for _, pw in ipairs(pending_workshops) do
        local eligible = 0
        for _, u in ipairs(citizens) do
            local adult = false
            pcall(function() adult = dfhack.units.isAdult(u) end)
            if adult then
                for _, name in ipairs(pw.required_labors) do
                    local lv = df.unit_labor[name]
                    if lv and u.status.labors[lv] == true then
                        eligible = eligible + 1
                        break
                    end
                end
            end
        end
        pw.eligible_builders = eligible
    end
    local farms = {
        plots = farm_plots, planting_jobs = farm_plant_jobs,
        planters = labor_coverage.PLANT or 0,
    }
    -- Work-equipment claims (DF 53 tool labors) and burrow confinement
    -- visibility: both silently block otherwise-eligible workers.
    -- The game hands tools (picks, axes) to particular workers: work_units[i] holds
    -- work_weapons[i]. A miner with no claim never digs, and a burrowed dwarf cannot
    -- work outside the burrow. Neither raises an announcement.
    local work_equipment = { claims = {}, burrowed_units = {} }
    pcall(function()
        local e = df.global.plotinfo.equipment
        if not e then return end
        for i = 0, #e.work_units - 1 do
            local uid = e.work_units[i]
            local iid = e.work_weapons[i]
            local u = df.unit.find(uid)
            local it = df.item.find(iid)
            local desc = nil
            if it then pcall(function() desc = dfhack.items.getReadableDescription(it) end) end
            work_equipment.claims[#work_equipment.claims + 1] = {
                unit_id = uid,
                unit_name = u and util.unit_name(u) or nil,
                item_id = iid,
                item = desc,
            }
        end
    end)
    local claims_by_unit = {}
    for _, c in ipairs(work_equipment.claims) do claims_by_unit[c.unit_id] = c end
    local burrowed_count = 0
    local miners_without_claim = {}
    for _, u in ipairs(citizens) do
        local ids = {}
        pcall(function()
            for _, bid in ipairs(u.burrows or {}) do ids[#ids + 1] = bid end
        end)
        if #ids > 0 then
            burrowed_count = burrowed_count + 1
            work_equipment.burrowed_units[#work_equipment.burrowed_units + 1] = {
                unit_id = u.id, name = util.unit_name(u), burrow_ids = ids,
            }
        end
        local mine_on = false
        pcall(function() mine_on = u.status.labors[df.unit_labor.MINE] == true end)
        if mine_on and not claims_by_unit[u.id] then
            miners_without_claim[#miners_without_claim + 1] = u.id
        end
    end
    work_equipment.miners_without_claim = miners_without_claim

    local warnings = {}
    for _, w in ipairs(dead_farms) do warnings[#warnings + 1] = w end
    if (labor_coverage.BUILD_CONSTRUCTION or 0) == 0 then
        warnings[#warnings + 1] = 'no adults have BUILD_CONSTRUCTION enabled; construction/deconstruction jobs will stall'
    end
    if wood_furnaces > 0 and (labor_coverage.BURN_WOOD or 0) == 0 then
        warnings[#warnings + 1] = 'WoodFurnace present but no adult has BURN_WOOD enabled'
    end
    if free_logs < 20 then
        warnings[#warnings + 1] = ('low free wood supply: %d log(s) available (<20); total WOOD items %d (locked workshop materials are excluded)')
            :format(supplies.free_logs, supplies.wood)
    end
    if (jobs_by_type['Dig'] or 0) > 0 and (labor_coverage.MINE or 0) == 0 then
        warnings[#warnings + 1] = 'Dig jobs pending but no adult has MINE enabled'
    end
    if (jobs_by_type['Plant Seeds'] or 0) > 0 and (labor_coverage.PLANT or 0) == 0 then
        warnings[#warnings + 1] = 'Plant Seeds jobs pending but no adult has PLANT enabled'
    end
    if (jobs_by_type['Prepare Meal'] or 0) > 0 and (labor_coverage.COOK or 0) == 0 then
        warnings[#warnings + 1] = 'Prepare Meal jobs pending but no adult has COOK enabled'
    end
    local warned_ws = {}
    for _, pw in ipairs(pending_workshops) do
        if (pw.eligible_builders or 0) == 0 and not warned_ws[pw.workshop_type] then
            warned_ws[pw.workshop_type] = true
            warnings[#warnings + 1] = string.format(
                '%s workshop construction pending (id %d) but no adult has any builder labor enabled (%s)',
                pw.workshop_type, pw.building_id, table.concat(pw.required_labors, '/'))
        end
    end
    if trader_items_excluded > 0 then
        warnings[#warnings + 1] = ('excluded %d trader-flagged item(s) from supply counts'):format(trader_items_excluded)
    end
    if burrowed_count > 0 then
        warnings[#warnings + 1] = ('%d citizen(s) assigned to burrows (confined to burrow tiles; out-of-burrow work will stall)'):format(burrowed_count)
    end
    if #miners_without_claim > 0 and (jobs_by_type['Dig'] or 0) > 0 then
        warnings[#warnings + 1] = ('%d miner(s) with MINE enabled have no work-tool claim while Dig jobs are pending; toggle them off/on in y -> Work Details if idle'):format(#miners_without_claim)
    end

    -- Recent announcements (uses the existing core op for consistent state).
    local anns, cancellations = {}, 0
    local okreg, registry = pcall(require, 'dfctl.registry')
    if okreg and registry and registry.ops and registry.ops['core.announcements'] then
        local d = registry.ops['core.announcements'].run({ limit = 30 }, { warn = function() end })
        if type(d) == 'table' and type(d.announcements) == 'table' then
            for _, a in ipairs(d.announcements) do
                local txt = tostring(a.text or '')
                if txt:lower():find('cancel', 1, true) then cancellations = cancellations + (a.repeat_count or 0) end
                if #anns < 5 then anns[#anns + 1] = txt end
            end
            anns.count = d.count or #d.announcements
        end
    end
    local announcements = { count = anns.count or 0, cancellation_notices = cancellations, sample = anns }

    -- Defense state.
    local squads, squad_members = 0, 0
    local gid = df.global.plotinfo.group_id
    local oksq, sqall = pcall(function() return df.global.world.squads.all end)
    if oksq and sqall then
        for i = 0, #sqall - 1 do
            local s = sqall[i]
            if s and s.entity_id == gid then squads = squads + 1 end
        end
    end
    for _, u in ipairs(citizens) do
        local sid = -1
        pcall(function() sid = u.military.squad_id end)
        if type(sid) == 'number' and sid >= 0 then squad_members = squad_members + 1 end
    end
    -- The civilian alert is what DFHack's gui/civ-alert raises and clears: the first
    -- entry of plotinfo.alerts, confining civilians to its burrows.
    local civalert_active, civalert_burrows = false, 0
    pcall(function()
        local civ = reqscript('gui/civ-alert')
        if civ then
            civalert_active = civ.can_clear_alarm() and true or false
            local list = df.global.plotinfo.alerts.list
            local st = list and list[1]
            if st then civalert_burrows = #st.burrows end
        end
    end)
    local defense = {
        bridges = bridges, bridges_raised = bridges_raised,
        levers = levers, levers_linked = levers_linked,
        squads = squads, squad_members = squad_members,
        civilian_alert_active = civalert_active,
        civilian_alert_burrows = civalert_burrows,
    }
    local trade = trade_telemetry(citizens)
    for _, tw in ipairs(trade.warnings or {}) do
        warnings[#warnings + 1] = tw
    end

    -- Persistent peak population and missing-citizen (death) tracking per fort.
    -- The game keeps no readable list of who has gone, so remember the citizens seen
    -- last time (in a file under run/, one entry per fort and world): anyone missing
    -- now is reported as dead or departed.
    local state, key = {}, tostring(fort or '?') .. '|' .. tostring(world or '?')
    local st_ok, loaded = pcall(util.read_json, STATE_PATH)
    if st_ok and type(loaded) == 'table' then state = loaded end
    local fstate = type(state[key]) == 'table' and state[key] or {}
    local old_known = type(fstate.known_ids) == 'table' and fstate.known_ids or {}
    local old_names = type(fstate.names) == 'table' and fstate.names or {}
    local deaths = type(fstate.deaths) == 'table' and fstate.deaths or {}
    for id, _ in pairs(old_known) do
        if not known_now[id] then
            deaths[#deaths + 1] = { unit_id = tonumber(id), name = old_names[id] or ('unit ' .. tostring(id)), detected = date }
        end
    end
    local peak = math.max(tonumber(fstate.peak_population) or 0, pop)

    local w = df.global.plotinfo.tasks.wealth
    local wealth = { created = w.total, imported = w.imported, exported = w.exported }
    local now = df.global.cur_year * YEAR_TICKS + df.global.cur_year_tick
    -- after loading an older save, forget what is now in the future
    local waves = {}
    for _, wv in ipairs(type(fstate.waves) == 'table' and fstate.waves or {}) do
        if wv.tick <= now then waves[#waves + 1] = wv end
    end
    -- New faces since last time: under a year old is a birth, anyone else arrived.
    -- Migrants trickle in over some days, so entries close together are one wave.
    -- Nothing is counted on the first call, when everyone would look new.
    local arrivals, births = 0, 0
    if next(old_known) then
        for _, u in ipairs(citizens) do
            if not old_known[tostring(u.id)] then
                if dfhack.units.getAge(u) < 1 then births = births + 1 else arrivals = arrivals + 1 end
            end
        end
    end
    if arrivals + births > 0 then
        local last = waves[#waves]
        if not last or now - last.tick > WAVE_GAP then
            last = { tick = now, date = date, arrivals = 0, births = 0 }
            waves[#waves + 1] = last
        end
        last.arrivals, last.births = last.arrivals + arrivals, last.births + births
    end
    while #waves > 20 do table.remove(waves, 1) end

    -- One row per season, updated on each call, so trends can be read later. Rows
    -- ahead of the current date (left by a reloaded save) are dropped.
    local season_index = math.floor(now / SEASON_TICKS)
    local seasons, row = {}, nil
    for _, s in ipairs(type(fstate.seasons) == 'table' and fstate.seasons or {}) do
        if s.index < season_index then seasons[#seasons + 1] = s
        elseif s.index == season_index then row = s end
    end
    row = row or { index = season_index, arrivals = 0, births = 0 }
    row.season = ('%d %s'):format(df.global.cur_year, SEASONS[season_index % 4 + 1])
    row.population = pop
    row.arrivals, row.births = row.arrivals + arrivals, row.births + births
    row.wealth, row.exported = wealth.created, wealth.exported
    row.goods, row.goods_value = goods.goods_count, goods.goods_value
    row.mood = median and STRESS_NAMES[math.floor(median + 1)] or nil
    row.food, row.drink = supplies.food_units_total, supplies.drinks_units
    row.bedrooms = bedrooms
    seasons[#seasons + 1] = row
    while #seasons > 40 do table.remove(seasons, 1) end
    beds.free_for_arrivals = math.max(0, beds.built - (pop - residents))
    local new_state = {
        peak_population = peak,
        known_ids = known_now,
        names = names_now,
        deaths = deaths,
        last_seen = date,
        last_population = pop,
        waves = waves,
        seasons = seasons,
    }
    state[key] = new_state
    pcall(function() util.write_file(STATE_PATH, util.json.encode(state)) end)
    local recent_deaths = {}
    for i = math.max(1, #deaths - 4), #deaths do recent_deaths[#recent_deaths + 1] = deaths[i] end
    local population = {
        alive = pop, residents = residents, peak = peak, fail_threshold = peak * 0.5,
        below_fail_threshold = pop < peak * 0.5,
        deaths_tracked = #deaths,
        recent_deaths = recent_deaths,
        last_wave = waves[#waves],
    }
    goods.craft_workshops = craft
    goods.caravans = {}
    for _, c in ipairs(trade.caravans) do
        goods.caravans[#goods.caravans + 1] = { entity_name = c.entity_name, sold_value = c.sold_value }
    end

    return {
        fort = fort, world = world, date = date,
        population = population,
        happiness = {
            median_category_index = median,
            median_category = median and STRESS_NAMES[math.floor(median + 1)] or nil,
            p10_worst_category_index = p10,
            p10_worst_category = p10 and STRESS_NAMES[p10 + 1] or nil,
            categories = stress_counts,
            sorted_category_indices = cats,
            worst_three = worst3,
            top_unmet_needs = unmet_list,
        },
        beds = beds,
        supplies = supplies,
        wealth = wealth,
        exports = goods,
        operations = ops,
        farms = farms,
        labor_coverage = labor_coverage,
        workshop_construction = pending_workshops,
        warnings = warnings,
        announcements = announcements,
        defense = defense,
        trade = trade,
        work_equipment = work_equipment,
    }
end

M["fort.history"] = function(args, ctx)
    local v, ve = M["fort.vitals"]({}, ctx)   -- brings the current season up to date
    if v == nil then return nil, ve end
    local state = util.read_json(STATE_PATH)
    local fstate = state and state[tostring(v.fort or '?') .. '|' .. tostring(v.world or '?')]
    if not fstate then return nil, 'no history recorded: could not read ' .. STATE_PATH end
    local rows, before = {}, nil
    for _, s in ipairs(fstate.seasons) do
        rows[#rows + 1] = {
            season = s.season, population = s.population, arrivals = s.arrivals, births = s.births,
            wealth = s.wealth, exported = s.exported,
            exported_this_season = before and s.exported - before or nil,
            goods = s.goods, goods_value = s.goods_value, mood = s.mood,
            food = s.food, drink = s.drink, bedrooms = s.bedrooms,
        }
        before = s.exported
    end
    return { seasons = rows }
end

M["fort.status"] = function(args, ctx)
    local core = require('dfctl.ops.core')
    local jobs_mod = require('dfctl.ops.jobs')
    local nobles_mod = require('dfctl.ops.nobles')
    local zone_mod = require('dfctl.ops.zone')
    local full, fe = util.bool_arg(args.full, 'full', false)
    if full == nil then return nil, fe end
    local out = {}
    local s, se = core["core.status"]({}, ctx)
    if s == nil then return nil, se end
    out.status = {
        world_loaded = s.world_loaded, map_loaded = s.map_loaded,
        fortress_mode = s.fortress_mode, paused = s.paused,
        raw_paused = s.raw_paused, panel_obscures_map = s.panel_obscures_map,
        focus = s.focus, fort = s.fort, world = s.world, date = s.date,
    }
    local v, ve = M["fort.vitals"]({}, ctx)
    if v == nil then return nil, ve end
    out.vitals = v
    out.moods = util.strange_moods()
    local limit, le = util.integer(args.limit or 20, 'limit', { min = 0, max = 1000 })
    if not limit then return nil, le end
    local reports_limit, rle = util.integer(args.reports_limit ~= nil and args.reports_limit or limit, 'reports_limit', { min = 0, max = 1000 })
    if not reports_limit then return nil, rle end
    local a, ae = core["core.announcements"]({ limit = limit, reports_limit = reports_limit }, ctx)
    out.notices = a or { error = ae }
    local jobs_limit, jle = util.integer(args.jobs_limit or 80, 'jobs_limit', { min = 1, max = 2000 })
    if not jobs_limit then return nil, jle end
    local jl, je = jobs_mod["jobs.list"]({ limit = jobs_limit }, ctx)
    if jl then
        local by_name, working = {}, 0
        for _, j in ipairs(jl.jobs) do
            local k = j.name or j.type or '?'
            by_name[k] = (by_name[k] or 0) + 1
            if j.working then working = working + 1 end
        end
        out.jobs = { count = jl.count, working = working, by_name = by_name, jobs = full and jl.jobs or nil }
    else
        out.jobs = { error = je }
    end
    local nl, ne = nobles_mod["nobles.list"]({}, ctx)
    local zl, ze = zone_mod["zone.list"]({}, ctx)
    local zones_by_unit = {}
    if zl then
        for _, z in ipairs(zl.zones) do
            if z.assigned_unit_id then
                local uid = z.assigned_unit_id
                zones_by_unit[uid] = zones_by_unit[uid] or {}
                zones_by_unit[uid][#zones_by_unit[uid] + 1] = {
                    id = z.id, type = z.type, name = z.name, pos = z.pos,
                    width = z.width, height = z.height,
                }
            end
        end
    end
    if nl then
        local active, vacant = {}, {}
        for _, asg in ipairs(nl.assignments) do
            if asg.active then
                if asg.vacant then
                    vacant[#vacant + 1] = asg
                else
                    local req = asg.requirements or {}
                    local zones = asg.unit_id and zones_by_unit[asg.unit_id] or {}
                    local function has_zone(t) for _, z in ipairs(zones) do if z.type == t then return true end end return false end
                    asg.owned_zones = zones
                    asg.satisfied = {
                        office = (not req.required_office or req.required_office <= 0) or has_zone('Office'),
                        bedroom = (not req.required_bedroom or req.required_bedroom <= 0) or has_zone('Bedroom'),
                        dining = (not req.required_dining or req.required_dining <= 0) or has_zone('DiningHall'),
                        tomb = (not req.required_tomb or req.required_tomb <= 0) or has_zone('Tomb'),
                    }
                    active[#active + 1] = asg
                end
            end
        end
        out.nobles = { active = active, vacant_active = vacant }
    else
        out.nobles = { error = ne }
    end
    if zl then
        local by_type = {}
        for _, z in ipairs(zl.zones) do
            local k = z.type or '?'
            by_type[k] = (by_type[k] or 0) + 1
        end
        out.zones = { count = zl.count, by_type = by_type, zones = full and zl.zones or nil }
    else
        out.zones = { error = ze }
    end
    return out
end

M._meta = {
    ["fort.history"] = { read = true, description = "One row per season watched: population, arrivals, births, wealth, exports, trade goods, mood, food, drink, bedrooms (values are the last seen in that season)", params = {} },
    ["fort.status"] = { read = true, description = "Composite all-in-one read-only status: core status + fort.vitals + visible notices (announcements + reports) + job counts + active/vacant nobles with room requirements + owned zones + zone counts (full=true also lists every job and zone); use one call per gameplay loop check", params = { "limit", "reports_limit", "jobs_limit", "full=false" } },
    ["fort.vitals"] = { read = true, description = "Composite fort vitals telemetry: population/peak/deaths tracked, median & worst stress, top unmet needs, beds/rooms, own-only food/drink/container/wood/stone/mechanism supplies (excludes trader-flagged leftovers), idle/jobs, farm/planting status, labor coverage + pending specialized-workshop builder-labor telemetry/blocker warnings, announcements/cancellations, bridge/lever/alert/squad defense state, wealth, exports (trade goods, craft workshops, caravan sales), last migrant wave", params = {} },
}

return M
