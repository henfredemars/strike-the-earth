-- Trading with caravans. These read what the depot and trade screens show and do
-- what their buttons do. Pressing the buttons themselves is bin/dfctl's job
-- (trade.open_ui, trade.offer_ui): the game must redraw in between.
local util = require('dfctl.util')
local M = {}

local STATES = { [0] = 'None', [1] = 'Approaching', [2] = 'AtDepot', [3] = 'Leaving', [4] = 'Stuck' }
local CRAFTS = { FIGURINE = true, AMULET = true, SCEPTER = true, CROWN = true, RING = true,
    EARRING = true, BRACELET = true, TOY = true, INSTRUMENT = true, GOBLET = true }
local TICKS_PER_DAY = 120   -- caravan time_remaining counts in tens of ticks

local function common()
    return reqscript('internal/caravan/common')
end

local function caravan()
    for _, c in ipairs(df.global.plotinfo.caravans) do
        if c.trade_state == 1 or c.trade_state == 2 then return c end
    end
end

local function depot()
    for _, b in ipairs(df.global.world.buildings.other.TRADE_DEPOT) do
        if b:getBuildStage() >= b:getMaxBuildStage() then return b end
    end
end

local function screen()
    local t = df.global.game.main_interface.trade
    if t.open and not t.choosing_merchant then return t end
end

local function describe(it)
    return util.utf8(dfhack.items.getDescription(it, 0, true))
end

-- The value as the broker sees it: a poor appraiser gets estimates ("~40").
local function shown_value(it, cv)
    local c = common()
    local text = c.obfuscate_value(c.get_perceived_value(it, cv))
    return tonumber((tostring(text):gsub('%D', ''))) or 0, tostring(text)
end

local function weight(it)
    local ok, w = pcall(function() return it.weight.whole end)
    return ok and w or 0
end

-- Lying in building b, as opposed to being part of what it was built from.
local function stored_in(it, b)
    for _, ci in ipairs(b.contained_items) do
        if ci.item == it then return ci.use_mode == df.building_item_role_type.TEMP end
    end
    return false
end

local function at_depot(it, d)
    return it.flags.in_building and dfhack.items.getHolderBuilding(it) == d and stored_in(it, d)
end

-- Finished goods waiting in a shop. The game's move-goods screen lists them.
local function in_workshop(it)
    local b = dfhack.items.getHolderBuilding(it)
    local t = b and b:getType()
    return (t == df.building_type.Workshop or t == df.building_type.Furnace) and stored_in(it, b) or false
end

local function being_hauled(it)
    local ref = it.flags.in_job and dfhack.items.getSpecificRef(it, df.specific_ref_type.JOB)
    return ref and ref.data.job.job_type == df.job_type.BringItemToDepot or false
end

-- Ours, loose or in a container, and allowed to leave the fort.
local function sellable(it, d)
    local f = it.flags
    if f.hostile or f.removed or f.dead_dwarf or f.spider_web or f.construction or f.encased
        or f.murder or f.trader or f.owned or f.garbage_collect or f.on_fire or f.forbid then
        return false
    end
    if f.in_inventory and not dfhack.items.getContainer(it) then return false end
    if f.in_building and not (d and at_depot(it, d)) then return false end
    if f.in_job and not being_hauled(it) then return false end
    local pos = xyz2pos(dfhack.items.getPosition(it))
    if not pos.x or not dfhack.maps.isTileVisible(pos) then return false end
    -- DFHack calls anything in a building untradeable, though it marks it fine.
    if (d and at_depot(it, d)) or in_workshop(it) then return true end
    return dfhack.items.canTradeWithContents(it)
end

-- Elves take great offence at wood and at anything from an animal.
local function offends(it, cv)
    if not cv then return false end
    local c = common()
    local info = dfhack.matinfo.decode(it)
    if not info then return false end
    if c.is_tree_lover_caravan(cv) and info.material.flags.WOOD then return true end
    if c.is_animal_lover_caravan(cv) and info.mode == 'creature' then return true end
    return false
end

M["trade.status"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local caravans = {}
    for _, c in ipairs(df.global.plotinfo.caravans) do
        if c.trade_state ~= 0 then
            local civ = df.historical_entity.find(c.entity)
            caravans[#caravans + 1] = {
                from = civ and util.translate_name(civ.name) or nil,
                race = civ and civ.entity_raw.code or nil,
                state = STATES[c.trade_state] or c.trade_state,
                days_left = math.floor(c.time_remaining / TICKS_PER_DAY),
                offended_by_wood = common().is_tree_lover_caravan(c) or nil,
            }
        end
    end
    local d = depot()
    local broker = dfhack.units.getUnitByNobleRole('broker')
    local out = { caravans = caravans, depot = d and d.id or nil, broker = broker and util.unit_name(broker) or nil,
        broker_at_depot = false, broker_called = false, goods_at_depot = 0, goods_being_hauled = 0,
        trade_screen_open = screen() ~= nil, popup = #df.global.world.status.popups > 0 }
    if screen() and screen().stillunloading ~= 0 then out.merchants_unloading = true end
    if d then
        out.broker_called = d.trade_flags.trader_requested
        for _, job in ipairs(d.jobs) do
            if job.job_type == df.job_type.TradeAtDepot then
                local worker = dfhack.job.getWorker(job)
                out.broker_at_depot = worker ~= nil and dfhack.buildings.containsTile(d, worker.pos.x, worker.pos.y)
                    and worker.pos.z == d.z
            end
        end
        local cv = caravan()
        for _, it in ipairs(df.global.world.items.other.IN_PLAY) do
            if at_depot(it, d) then
                if not it.flags.trader and sellable(it, d) then out.goods_at_depot = out.goods_at_depot + 1 end
            elseif being_hauled(it) then
                out.goods_being_hauled = out.goods_being_hauled + 1
            end
        end
    end
    local step
    if not d then step = 'build a trade depot (build.trade_depot)'
    elseif not caravan() then step = 'no caravan now; make goods and wait (they come in autumn first)'
    elseif out.popup then step = 'ui.dismiss_popup'
    elseif not broker then step = 'nobles.assign position=BROKER unit_id=UNIT'
    elseif out.goods_at_depot + out.goods_being_hauled == 0 then step = 'trade.haul goods=crafts'
    elseif not out.broker_called then step = 'run bin/dfctl trade.call_broker'
    elseif not out.broker_at_depot then step = 'let a day pass: the broker is on the way'
    elseif not out.trade_screen_open then step = 'run bin/dfctl trade.open_ui'
    else step = 'trade.list, then bin/dfctl trade.offer_ui give=[ids] take=[ids]' end
    out.next_step = step
    return out
end

local function ids_of(value, name)
    if value == nil then return {} end
    if type(value) ~= 'table' then value = { value } end
    local set = {}
    for _, v in ipairs(value) do
        local n = tonumber(v)
        if not n then return nil, name .. ' must be a list of item ids' end
        set[n] = true
    end
    return set
end

M["trade.goods"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local limit, le = util.integer(args.limit or 100, 'limit', { min = 1, max = 2000 })
    if not limit then return nil, le end
    local d, cv = depot(), caravan()
    local rows = {}
    for _, it in ipairs(df.global.world.items.other.IN_PLAY) do
        local t = util.type_name(it)
        if (args.all or CRAFTS[t] or (d and at_depot(it, d))) and sellable(it, d) then
            local value = shown_value(it, cv)
            rows[#rows + 1] = { id = it.id, name = describe(it), type = t, value = value,
                at_depot = d and at_depot(it, d) or false, hauling = being_hauled(it),
                banned = not dfhack.items.checkMandates(it) or nil }
        end
    end
    table.sort(rows, function(a, b) if a.value ~= b.value then return a.value > b.value end return a.id < b.id end)
    local out = {}
    for i = 1, math.min(limit, #rows) do out[i] = rows[i] end
    return { count = #rows, items = out }
end

M["trade.haul"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local d, cv = depot(), caravan()
    if not d then return nil, 'no finished trade depot' end
    if not cv then return nil, 'no caravan is here or on the way' end
    local ids, ie = ids_of(args.ids, 'ids')
    if not ids then return nil, ie end
    local kind = args.type and tostring(args.type):upper() or nil
    if kind and df.item_type[kind] == nil then return nil, 'unknown item type: ' .. kind end
    local crafts = args.goods == 'crafts'
    if next(ids) == nil and not kind and not crafts then
        return nil, 'say what to haul: goods=crafts, type=ITEM_TYPE or ids=[...]'
    end
    local upto
    if args.value ~= nil then
        local e
        upto, e = util.integer(args.value, 'value', { min = 1 }); if not upto then return nil, e end
    end
    local marked, total, skipped, earlier, refused = 0, 0, 0, 0, {}
    for _, it in ipairs(df.global.world.items.other.IN_PLAY) do
        local t = util.type_name(it)
        local wanted = (ids[it.id] or t == kind or (crafts and CRAFTS[t])) and sellable(it, d)
        if wanted and (at_depot(it, d) or being_hauled(it)) then
            earlier = earlier + 1
        elseif wanted then
            local offence, allowed = offends(it, cv), dfhack.items.checkMandates(it)
            if offence or not allowed then
                skipped = skipped + 1
                if #refused < 10 then
                    refused[#refused + 1] = { id = it.id, item = describe(it),
                        why = offence and 'these merchants take offence at what it is made of'
                            or 'an export mandate forbids it (nobles.demands shows whose, and how long)' }
                end
            elseif not (upto and total >= upto) and dfhack.items.markForTrade(it, d) then
                marked = marked + 1
                total = total + shown_value(it, cv)
            end
        end
    end
    if skipped > 0 then
        ctx.warn(skipped .. ' items left behind: banned from export, or an offence to these merchants')
    end
    if marked == 0 then ctx.warn('nothing was marked; see trade.goods') end
    -- "earlier": matching goods already at the depot or on their way there
    return { marked = marked, value = total, earlier = earlier, refused = #refused > 0 and refused or nil }
end

-- The animal in a cage, which the screen names: kind, sex, age and what it is good for.
local function caged_animal(it)
    local ref = dfhack.items.getGeneralRef(it, df.general_ref_type.CONTAINS_UNIT)
    local u = ref and df.unit.find(ref.unit_id)
    if not u then return nil end
    local is = dfhack.units
    return { species = util.utf8(is.getRaceReadableName(u)), adult = is.isAdult(u),
        sex = is.isFemale(u) and 'female' or is.isMale(u) and 'male' or 'none',
        uses = util.animal_uses(u) }
end

-- The merchants' race, e.g. "ELF"; elves will not take anything made of wood.
local function trader_race(t)
    local civ = t.civ
    local raw = civ and civ.race >= 0 and df.global.world.raws.creatures.all[civ.race]
    return raw and raw.creature_id or nil
end

local function wooden(item)
    local mat = dfhack.matinfo.decode(item)
    return mat ~= nil and mat.material.flags.WOOD == true or nil
end

local function entries(t, side)
    local rows = {}
    for i, it in ipairs(t.good[side]) do
        local value, text = shown_value(it, t.mer)
        rows[#rows + 1] = { side = side == 0 and 'theirs' or 'ours', id = it.id, name = describe(it),
            type = util.type_name(it), animal = caged_animal(it), value = value, shown = text, weight = weight(it),
            selected = t.goodflag[side][i].selected, wooden = wooden(it) }
    end
    return rows
end

M["trade.list"] = function(args, ctx)
    local t = screen()
    if not t then return nil, 'the trade screen is not open (bin/dfctl trade.open_ui)' end
    local side = args.side and tostring(args.side) or nil
    if side and side ~= 'ours' and side ~= 'theirs' then return nil, 'side must be ours or theirs' end
    local kind = args.type and tostring(args.type):upper() or nil
    local rows = {}
    for s = 0, 1 do
        if not side or (side == 'theirs') == (s == 0) then
            for _, row in ipairs(entries(t, s)) do
                if not kind or row.type == kind then rows[#rows + 1] = row end
            end
        end
    end
    local limit, le = util.integer(args.limit or 100, 'limit', { min = 1, max = 2000 })
    if not limit then return nil, le end
    local out = {}
    for i = 1, math.min(limit, #rows) do out[i] = rows[i] end
    local counter
    if t.counter_offer then
        counter = {}
        for _, it in ipairs(t.counter_offer_item) do
            counter[#counter + 1] = { id = it.id, name = describe(it), value = shown_value(it, t.mer) }
        end
    end
    if #rows > #out then
        ctx.warn(('only %d of %d rows shown: narrow with side= or type=, or raise limit='):format(#out, #rows))
    end
    return { count = #rows, returned = #out, items = out, counter_offer = counter, trader = trader_race(t),
        counter_pending = t.counter_offer or nil }
end

-- What the depot's "Broker requested at depot" button does: the request flag and one job for it.
M["trade.call_broker"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local d = depot()
    if not d then return nil, 'no finished trade depot' end
    if not dfhack.units.getUnitByNobleRole('broker') then
        return nil, 'no broker: nobles.assign position=BROKER unit_id=UNIT'
    end
    for _, job in ipairs(d.jobs) do
        if job.job_type == df.job_type.TradeAtDepot then return { broker_called = true, already = true } end
    end
    local job = df.job:new()
    job.job_type = df.job_type.TradeAtDepot
    job.pos.x, job.pos.y, job.pos.z = -30000, -30000, -30000
    job.general_refs:insert('#', { new = df.general_ref_building_holderst, building_id = d.id })
    d.jobs:insert('#', job)
    dfhack.job.linkIntoWorld(job, true)
    d.trade_flags.trader_requested = true
    return { broker_called = true, next_step = 'let a day pass, then trade.status' }
end

-- Tick exactly these boxes on the trade screen.
M["trade.select_ui"] = function(args, ctx)
    local t = screen()
    if not t then return nil, 'the trade screen is not open (bin/dfctl trade.open_ui)' end
    local want = {}
    for side, name in pairs({ [0] = 'take', [1] = 'give' }) do
        local ids, e = ids_of(args[name], name)
        if not ids then return nil, e end
        want[side] = ids
    end
    local out = { give_value = 0, take_value = 0, take_weight = 0 }
    -- Check both lists whole before ticking anything: a half-ticked screen gets traded.
    for side = 0, 1 do
        for _, flags in ipairs(t.goodflag[side]) do flags.selected = false end
    end
    for side = 0, 1 do
        local found = {}
        for _, it in ipairs(t.good[side]) do
            if want[side][it.id] then
                found[it.id] = true
                local value = shown_value(it, t.mer)
                if side == 0 then
                    out.take_value = out.take_value + value
                    out.take_weight = out.take_weight + weight(it)
                elseif offends(it, t.mer) then
                    return nil, ('item %d would offend these merchants; nothing was ticked'):format(it.id)
                else
                    out.give_value = out.give_value + value
                end
            end
        end
        for id in pairs(want[side]) do
            if not found[id] then
                return nil, ('item %d is not on the %s side of the trade screen; nothing was ticked'):format(
                    id, side == 0 and 'merchant' or 'fort')
            end
        end
    end
    for side = 0, 1 do
        for i, it in ipairs(t.good[side]) do t.goodflag[side][i].selected = want[side][it.id] == true end
    end
    return out
end

M["ui.dismiss_popup"] = function(args, ctx)
    local popups = df.global.world.status.popups
    if #popups == 0 then return { dismissed = 0 } end
    local texts = {}
    while #popups > 0 do
        local p = popups[0]
        texts[#texts + 1] = util.utf8(p.text)
        popups:erase(0)
        p:delete()
    end
    return { dismissed = #texts, text = texts }
end

M._meta = {
    ["trade.status"] = { read = true, description = "Caravan, depot, broker and goods: where a trade stands and the next step", params = {} },
    ["trade.goods"] = { read = true, description = "Our goods that can be sold, dearest first, valued as the broker sees them; all=true for more than crafts", params = { "all", "limit" } },
    ["trade.haul"] = { read = false, description = "Mark goods to be carried to the depot (needs a caravan)", params = { "goods=crafts", "type", "ids", "value" } },
    ["trade.list"] = { read = true, description = "Both sides of the open trade screen; a cage with an animal has animal: species, sex, adult, uses", params = { "side=ours|theirs", "type", "limit" } },
    ["trade.call_broker"] = { read = false, description = "Ask the broker to come to the depot, as the depot's button does", params = {} },
    ["trade.select_ui"] = { read = false, description = "Tick these items on the open trade screen (trade.offer_ui does this and then presses Trade)", params = { "give", "take" } },
    ["ui.dismiss_popup"] = { read = false, description = "Read and close the full-screen message box (its Okay button)", params = {} },
}

return M
