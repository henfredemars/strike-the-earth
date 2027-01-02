-- Citizens and animals: who they are, their labors and work details, and what a
-- player can set on them (nicknames, dedication, slaughter, training, pastures).
local util = require('dfctl.util')
local utils = require('utils')
local M = {}

local function labor_list()
    local out = {}
    local e = df.unit_labor
    for i = e._first_item, e._last_item do
        local name = tostring(e[i])
        if name and not name:match('^UNUSED') and name ~= 'NONE' then
            out[#out + 1] = { id = i, name = name }
        end
    end
    return out
end

local function labor_value(name)
    if type(name) == 'number' then return name, tostring(df.unit_labor[name]) end
    if type(name) ~= 'string' then return nil, 'labor must be a string or number' end
    local v = df.unit_labor[name]
    if v == nil then return nil, 'unknown labor: ' .. name end
    return v, name
end

M["units.list"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local only_citizens, ce = util.bool_arg(args.citizens, 'citizens', true)
    if only_citizens == nil then return nil, ce end
    local only_alive, ae = util.bool_arg(args.alive, 'alive', true)
    if only_alive == nil then return nil, ae end
    local labor, labor_name
    if args.labor then
        local e
        labor, e = labor_value(args.labor)
        if not labor then return nil, e end
        labor_name = e
    end
    local name_filter = args.name and tostring(args.name):lower() or nil
    local limit, e = util.integer(args.limit or 200, 'limit', { min = 1, max = 2000 })
    if not limit then return nil, e end
    local out = {}
    local source = only_citizens and dfhack.units.getCitizens() or util.all_units()
    for _, u in ipairs(source) do
        -- others the player cannot see (unexplored caverns, ambushers) stay unlisted
        if (not only_alive or dfhack.units.isAlive(u)) and (only_citizens or not dfhack.units.isHidden(u)) then
            local b = util.unit_brief(u)
            local keep = true
            if labor and not (u.status.labors[labor] == true) then keep = false end
            if keep and name_filter and not tostring(b.name or ''):lower():find(name_filter, 1, true) then keep = false end
            if keep and args.profession and tostring(b.profession or ''):lower() ~= tostring(args.profession):lower() then keep = false end
            if keep then out[#out + 1] = b end
        end
    end
    table.sort(out, function(a, b) return (a.id or 0) < (b.id or 0) end)
    local total = #out
    if total > limit then
        for i = total, limit + 1, -1 do out[i] = nil end
    end
    return { count = total, returned = #out, filter = { citizens = only_citizens, alive = only_alive, labor = labor_name, name = args.name }, units = out }
end

M["units.detail"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local id, e = util.integer(args.id, 'id', { min = 0 })
    if not id then return nil, e end
    local u = util.unit_by_id(id)
    if not u then return nil, 'no unit with id ' .. id end
    local out = util.unit_brief(u)
    out.race_readable = (function() local ok, v = pcall(dfhack.units.getRaceReadableName, u); return ok and v or nil end)()
    out.profession_name = (function() local ok, v = pcall(dfhack.units.getProfessionName, u); return ok and v or nil end)()
    out.custom_profession = u.custom_profession ~= '' and u.custom_profession or nil
    out.age = (function() local ok, v = pcall(dfhack.units.getAge, u); return ok and v or nil end)()
    out.stress_category = (function() local ok, v = pcall(dfhack.units.getStressCategory, u); return ok and v or nil end)()
    out.job_available = (function() local ok, v = pcall(dfhack.units.isJobAvailable, u); return ok and v or nil end)()
    out.noble_positions = {}
    pcall(function()
        for _, np in ipairs(dfhack.units.getNoblePositions(u) or {}) do
            local pname = nil
            pcall(function() pname = dfhack.translation.translateName(np.position.name, true) end)
            out.noble_positions[#out.noble_positions + 1] = {
                position = pname,
                assignment_id = np.assignment and np.assignment.id or nil,
                entity_id = np.entity and np.entity.id or nil,
            }
        end
    end)
    out.equipment_count = (function() local ok, v = pcall(function() return #u.inventory end); return ok and v or nil end)()
    out.burrows = {}
    for _, bid in ipairs(u.burrows or {}) do out.burrows[#out.burrows + 1] = bid end
    out.labors = {}
    local labors = labor_list()
    for _, l in ipairs(labors) do
        if u.status.labors[l.id] == true then out.labors[#out.labors + 1] = l.name end
    end
    return out
end

local function set_one(u, lv, on)
    u.status.labors[lv] = on and true or false
end

M["units.set_labor"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local id, e = util.integer(args.id, 'id', { min = 0 })
    if not id then return nil, e end
    local u = util.unit_by_id(id)
    if not u then return nil, 'no unit with id ' .. id end
    local on, oe = util.bool_arg(args.enabled, 'enabled', true)
    if on == nil then return nil, oe end
    local labors = args.labors
    local all, ale = util.bool_arg(args.all, 'all', false)
    if all == nil then return nil, ale end
    if all or labors == 'all' or labors == '*' then
        if args.labors ~= nil and args.labors ~= 'all' and args.labors ~= '*' then
            ctx.warn('all=true overrides the provided labors list; toggling every labor')
        end
        labors = {}
        for _, l in ipairs(labor_list()) do labors[#labors + 1] = l.name end
    elseif type(labors) == 'string' then
        labors = { labors }
    elseif type(labors) ~= 'table' then
        return nil, 'labors must be an array of labor names, or "all"/all=true to target every labor'
    end
    if #labors == 0 then
        return nil, 'labors must not be empty; pass labor names or all=true'
    end
    local changed = {}
    for _, name in ipairs(labors) do
        local lv, lname = labor_value(name)
        if not lv then return nil, lname end
        if u.status.labors[lv] ~= on then
            set_one(u, lv, on)
            changed[#changed + 1] = { labor = lname, enabled = on }
        end
    end
    return { unit_id = id, name = util.unit_name(u), changed = changed }
end

local PRESETS = {
    miner = { 'MINE' },
    woodcutter = { 'CUTWOOD' },
    carpenter = { 'CARPENTER', 'WOOD_CRAFT' },
    mason = { 'MASON', 'STONECUTTER' },
    stonecrafter = { 'STONE_CRAFT', 'STONE_CARVER' },
    engraver = { 'ENGRAVER', 'STONE_CARVER' },
    farmer = { 'PLANT', 'PROCESS_PLANT', 'HERBALIST' },
    brewer = { 'BREWER', 'PLANT' },
    cook = { 'COOK' },
    fisher = { 'FISH', 'CLEAN_FISH' },
    hunter = { 'HUNT', 'BUTCHER', 'TRAPPER', 'DISSECT_VERMIN' },
    smith = { 'SMELT', 'FORGE_WEAPON', 'FORGE_ARMOR', 'FORGE_FURNITURE', 'METAL_CRAFT' },
    mechanic = { 'MECHANIC', 'SIEGECRAFT', 'SIEGEOPERATE' },
    clothier = { 'CLOTHESMAKER', 'WEAVER', 'DYER', 'SPINNER' },
    leatherworker = { 'LEATHER', 'TANNER' },
    craftsdwarf = { 'WOOD_CRAFT', 'STONE_CRAFT', 'BONE_CARVE' },
    doctor = { 'DIAGNOSE', 'SURGERY', 'BONE_SETTING', 'SUTURING', 'DRESSING_WOUNDS', 'FEED_WATER_CIVILIANS', 'RECOVER_WOUNDED' },
    hauler = { 'HAUL_STONE', 'HAUL_WOOD', 'HAUL_BODY', 'HAUL_FOOD', 'HAUL_REFUSE', 'HAUL_ITEM', 'HAUL_FURNITURE', 'HAUL_ANIMALS' },
    broker = { 'HAUL_TRADE' },
}

M["units.apply_preset"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local preset_name = tostring(args.preset or '')
    local preset = PRESETS[preset_name]
    if not preset then
        local names = util.sorted_keys(PRESETS)
        return nil, 'unknown preset; choices: ' .. table.concat(names, ', ')
    end
    -- Keep construction workable: only the 'military' preset (if one is added)
    -- should strip BUILD_CONSTRUCTION. Clearing it on civilians caused
    -- Construct/Destroy Building jobs to sit unclaimed indefinitely.
    local effective = {}
    local has_build = false
    for _, name in ipairs(preset) do
        effective[#effective + 1] = name
        if name == 'BUILD_CONSTRUCTION' then has_build = true end
    end
    if not has_build and preset_name ~= 'military' then
        effective[#effective + 1] = 'BUILD_CONSTRUCTION'
    end
    local replace, re = util.bool_arg(args.replace, 'replace', false)
    if replace == nil then return nil, re end
    local units = {}
    if args.unit_ids ~= nil then
        if type(args.unit_ids) ~= 'table' then
            return nil, 'unit_ids must be an array of unit ids (omit it to target all citizens)'
        end
        if #args.unit_ids == 0 then
            return nil, 'unit_ids must not be empty; omit it to target all citizens'
        end
        for i, raw_id in ipairs(args.unit_ids) do
            local id, ide = util.integer(raw_id, ('unit_ids[%d]'):format(i), { min = 0 })
            if not id then return nil, ide end
            local u = util.unit_by_id(id)
            if not u then return nil, 'no unit with id ' .. tostring(id) end
            units[#units + 1] = u
        end
    else
        units = dfhack.units.getCitizens()
    end
    if replace then
        ctx.warn('replace mode clears all other labors on the selected units')
    end
    local changed = {}
    for _, u in ipairs(units) do
        local c = {}
        if replace then
            for _, l in ipairs(labor_list()) do
                if u.status.labors[l.id] == true and not (function()
                    for _, p in ipairs(effective) do if p == l.name then return true end end
                    return false
                end)() then
                    set_one(u, l.id, false)
                    c[#c + 1] = { labor = l.name, enabled = false }
                end
            end
        end
        for _, name in ipairs(effective) do
            local lv = df.unit_labor[name]
            if lv and u.status.labors[lv] ~= true then
                set_one(u, lv, true)
                c[#c + 1] = { labor = name, enabled = true }
            end
        end
        if #c > 0 then changed[#changed + 1] = { unit_id = u.id, name = util.unit_name(u), changes = c } end
    end
    return { preset = args.preset, replace = replace, units_affected = #changed, changed = changed }
end

local function adults()
    local out = {}
    for _, u in ipairs(dfhack.units.getCitizens()) do
        if dfhack.units.isAdult(u) then out[#out + 1] = u end
    end
    return out
end

-- A unit's skills, best first; ones that go with a labor come before the rest.
local function unit_skills(u)
    local out = {}
    local soul = u.status.current_soul
    for _, s in ipairs(soul and soul.skills or {}) do
        out[#out + 1] = {
            id = s.id, name = df.job_skill[s.id], labor = df.job_skill.attrs[s.id].labor,
            level = dfhack.units.getNominalSkill(u, s.id, true),
        }
    end
    table.sort(out, function(a, b)
        local la, lb = a.labor ~= df.unit_labor.NONE, b.labor ~= df.unit_labor.NONE
        if la ~= lb then return la end
        if a.level ~= b.level then return a.level > b.level end
        return a.id < b.id
    end)
    return out
end

-- skill= takes a skill name (MASONRY) or a labor name (MASON).
local function wanted_skills(name)
    local want, names = {}, {}
    name = tostring(name):upper()
    local labor = df.unit_labor[name]
    for id = 0, df.job_skill._last_item do
        local skill = df.job_skill[id]
        if skill then
            local its = df.job_skill.attrs[id].labor
            if skill == name or (labor and labor ~= df.unit_labor.NONE and its == labor) then want[id] = true end
            if its ~= df.unit_labor.NONE then names[#names + 1] = skill end
        end
    end
    if not next(want) then
        return nil, 'unknown skill or labor: ' .. name .. '; skills: ' .. table.concat(names, ', ')
    end
    return want
end

M["units.roster"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local only_idle, ie = util.bool_arg(args.idle, 'idle', false)
    if only_idle == nil then return nil, ie end
    local want
    if args.skill ~= nil then
        local e
        want, e = wanted_skills(args.skill)
        if not want then return nil, e end
    end
    local out = {}
    for _, u in ipairs(adults()) do
        local skills, level = unit_skills(u), nil
        for i, s in ipairs(skills) do
            if want and want[s.id] and (not level or s.level > level) then
                level = s.level
                table.insert(skills, 1, table.remove(skills, i))
            end
        end
        local idle = dfhack.units.isJobAvailable(u) and true or false
        if (not want or level) and (idle or not only_idle) then
            local top, labors, off, posts = {}, {}, {}, {}
            for i = 1, math.min(5, #skills) do top[i] = skills[i].name .. ' ' .. skills[i].level end
            local hauls = 0
            for _, l in ipairs(labor_list()) do
                local on = u.status.labors[l.id] == true
                if l.name:match('^HAUL') then
                    if on then hauls = hauls + 1 end
                elseif on then labors[#labors + 1] = l.name
                else off[#off + 1] = l.name end
            end
            for _, np in ipairs(dfhack.units.getNoblePositions(u) or {}) do
                posts[#posts + 1] = np.position.code
            end
            local brief = util.unit_brief(u)
            -- most dwarves do nearly everything: list whichever side is shorter
            local mostly = #labors > #off
            out[#out + 1] = {
                labors = not mostly and labors or nil, labors_off = mostly and off or nil,
                id = u.id, name = brief.name, profession = brief.profession, idle = idle,
                level = level, skills = top, haul_labors = hauls,
                squad_id = brief.squad_id, posts = posts,
            }
        end
    end
    table.sort(out, function(a, b)
        if (a.level or 0) ~= (b.level or 0) then return (a.level or 0) > (b.level or 0) end
        return a.id < b.id
    end)
    return { count = #out, units = out }
end

-- Work a fort can hardly do without, by labor.
local ESSENTIAL = {
    { 'MINE', 'mine' }, { 'CUTWOOD', 'cut wood' }, { 'BUILD_CONSTRUCTION', 'build' },
    { 'CARPENTER', 'do carpentry' }, { 'MASON', 'do masonry' }, { 'STONE_CRAFT', 'make stone crafts' },
    { 'MECHANIC', 'make mechanisms' }, { 'PLANT', 'farm' }, { 'BREWER', 'brew' }, { 'COOK', 'cook' },
}

M["units.suggest_labors"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local all, best, gaps = adults(), {}, {}
    for _, e in ipairs(ESSENTIAL) do
        local labor, on = df.unit_labor[e[1]], false
        for _, u in ipairs(all) do on = on or u.status.labors[labor] == true end
        if not on then gaps[#gaps + 1] = ('nobody can %s (%s is off for every adult)'):format(e[2], e[1]) end
    end
    for _, u in ipairs(all) do
        for _, s in ipairs(unit_skills(u)) do
            if s.labor ~= df.unit_labor.NONE and s.level >= 1 then
                local b = best[s.id]
                if not b or s.level > b.level then
                    b = { level = s.level, unit = u, labor = s.labor, name = s.name, on = false }
                    best[s.id] = b
                end
                if s.level == b.level and u.status.labors[s.labor] == true then b.on = true end
            end
        end
    end
    for id = 0, df.job_skill._last_item do
        local b = best[id]
        if b and not b.on then
            gaps[#gaps + 1] = ('best %s is %s (id %d, level %d), who has %s off'):format(
                b.name, util.unit_name(b.unit), b.unit.id, b.level, df.unit_labor[b.labor])
        end
    end
    return { count = #gaps, gaps = gaps }
end

-- A dwarf's character as their sheet shows it: stress, personality traits (0-100,
-- 50 average), values, needs (negative focus_level is unmet), likes, attributes and
-- enabled labors. Parts are read inside pcall because not every unit has them.
M["units.profile"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local id, e = util.integer(args.id, 'id', { min = 0 }); if not id then return nil, e end
    local u = util.unit_by_id(id)
    if not u then return nil, 'no unit with id ' .. id end
    local out = {
        id = id,
        name = util.unit_name(u),
        position = (function() local ok, x, y, z = pcall(dfhack.units.getPosition, u); if ok and x then return { x = x, y = y, z = z } end end)(),
        profession = util.unit_brief(u).profession,
        stress_category = (function() local ok, v = pcall(dfhack.units.getStressCategory, u); return ok and v or nil end)(),
        job_available = (function() local ok, v = pcall(dfhack.units.isJobAvailable, u); return ok and v or nil end)(),
        alive = dfhack.units.isAlive(u),
        traits = {},
        values = {},
        needs = {},
        preferences = {},
        mental_attributes = {},
        physical_attributes = {},
    }
    local soul = u.status and u.status.current_soul or nil
    if soul then
        local pers = soul.personality
        if pers then
            out.stress = pers.stress
            out.longterm_stress = pers.longterm_stress
            out.current_focus = pers.current_focus
            out.combat_hardened = pers.combat_hardened
            out.likes_outdoors = pers.likes_outdoors
            pcall(function()
                for k, v in pairs(pers.traits) do
                    if type(v) == 'number' then out.traits[tostring(k)] = v end
                end
            end)
            pcall(function()
                for i = 0, #pers.values - 1 do
                    local v = pers.values[i]
                    local tname = nil
                    pcall(function() tname = tostring(df.value_type[v.type] or v.type) end)
                    out.values[#out.values + 1] = { type = tname, strength = v.strength }
                end
            end)
            pcall(function()
                for i = 0, #pers.needs - 1 do
                    local nd = pers.needs[i]
                    local nname = nil
                    pcall(function() nname = tostring(df.need_type[nd.id] or nd.id) end)
                    out.needs[#out.needs + 1] = {
                        need = nname, id = nd.id,
                        need_level = nd.need_level, focus_level = nd.focus_level,
                        deity_id = nd.deity_id ~= nil and nd.deity_id or nil,
                    }
                end
            end)
        end
        pcall(function()
            for i = 0, #soul.preferences - 1 do
                local pr = soul.preferences[i]
                local p_out = {}
                for k, v in pairs(pr) do
                    local kn = tostring(k)
                    if type(v) == 'number' then
                        if kn == 'item_type' then p_out.item_type = tostring(df.item_type[v] or v)
                        elseif kn == 'mattype' then
                            p_out.mat_type = v
                        elseif kn == 'matindex' or kn == 'mat_index' then
                            p_out.mat_index = v
                        else p_out[kn] = v end
                    elseif type(v) == 'string' and v ~= '' then
                        p_out[kn] = tostring(v)
                    end
                end
                out.preferences[#out.preferences + 1] = p_out
            end
        end)
        pcall(function()
            local e = df.mental_attribute_type
            for k = e._first_item, e._last_item do
                local nm = tostring(e[k])
                if not nm:match('^UNUSED') then
                    local ok, val = pcall(dfhack.units.getMentalAttrValue, u, k)
                    if ok then out.mental_attributes[nm] = val end
                end
            end
        end)
        pcall(function()
            local e = df.physical_attribute_type
            for k = e._first_item, e._last_item do
                local nm = tostring(e[k])
                if not nm:match('^UNUSED') then
                    local ok, val = pcall(dfhack.units.getPhysicalAttrValue, u, k)
                    if ok then out.physical_attributes[nm] = val end
                end
            end
        end)
    end
    out.enabled_labors = {}
    for _, l in ipairs(labor_list()) do
        if u.status.labors[l.id] == true then out.enabled_labors[#out.enabled_labors + 1] = l.name end
    end
    return out
end

local function work_details_vec()
    local ok, vec = pcall(function() return df.global.plotinfo.labor_info.work_details end)
    if not ok or not vec then return nil end
    return vec
end

local function find_work_detail(detail_arg)
    local vec = work_details_vec()
    if not vec then return nil, 'work details unavailable' end
    local as_num = tonumber(detail_arg)
    if as_num and as_num == math.floor(as_num) and as_num >= 0 and as_num < #vec then
        return vec[as_num], as_num
    end
    local want = tostring(detail_arg or ''):lower()
    for i = 0, #vec - 1 do
        local nm = vec[i].name and util.utf8(tostring(vec[i].name)):lower() or ''
        if nm == want then return vec[i], i end
    end
    return nil, 'no work detail named/indexed ' .. tostring(detail_arg)
end

-- Whether some work detail still lets this unit do the labor.
local function labor_granted(labor, unit_id)
    local vec = work_details_vec()
    for i = 0, #vec - 1 do
        local d = vec[i]
        if d.allowed_labors[labor] then
            local mode = tostring(df.work_detail_mode[d.flags.mode])
            if mode == 'EverybodyDoesThis' then return true end
            if mode == 'OnlySelectedDoesThis' then
                for j = 0, #d.assigned_units - 1 do
                    if d.assigned_units[j] == unit_id then return true end
                end
            end
        end
    end
    return false
end

local function detail_labors(wd)
    local out = {}
    for i = 0, #wd.allowed_labors - 1 do
        if wd.allowed_labors[i] then out[i] = true end
    end
    return out
end

-- Take labors from those on a detail unless another detail still gives them.
local function withdraw(labors, unit_ids)
    local n = 0
    for _, id in ipairs(unit_ids) do
        local u = util.unit_by_id(id)
        if u then
            for lv in pairs(labors) do
                if u.status.labors[lv] and not labor_granted(lv, id) then set_one(u, lv, false); n = n + 1 end
            end
        end
    end
    return n
end

M["units.set_work_detail_mode"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local detail_arg = args.detail or args.work_detail or args.name
    if detail_arg == nil then return nil, 'detail (work detail name or index) is required' end
    local wd, wd_index = find_work_detail(detail_arg)
    if not wd then return nil, wd_index end
    local mode_arg = tostring(args.mode or ''):lower()
    local mode_val, choices = nil, {}
    for i = 0, 12 do
        local nm = df.work_detail_mode[i]
        if nm ~= nil then
            nm = tostring(nm)
            choices[#choices + 1] = nm
            if nm:lower() == mode_arg then mode_val = i end
        end
    end
    if mode_val == nil then
        return nil, 'unknown work detail mode: ' .. tostring(args.mode) .. ' (choices: ' .. table.concat(choices, ', ') .. ')'
    end
    local before = tostring(df.work_detail_mode[wd.flags.mode] or wd.flags.mode)
    wd.flags.mode = mode_val
    local after = tostring(df.work_detail_mode[wd.flags.mode] or wd.flags.mode)
    -- Do NOT call dfhack.units.setAutomaticProfessions here: in DF 53.18 it
    -- enables every labor on the unit. Work detail mode changes only alter who
    -- is allowed to perform the detail's allowed labors.
    local disabled = 0
    if after ~= 'EverybodyDoesThis' then
        local ids = {}
        for _, u in ipairs(dfhack.units.getCitizens()) do ids[#ids + 1] = u.id end
        disabled = withdraw(detail_labors(wd), ids)
    end
    return { detail = wd.name and util.utf8(tostring(wd.name)) or nil, index = wd_index, before = before, after = after,
             labors_disabled = disabled }
end

-- The game's "specialized" lock: the dwarf does only the jobs of the work details
-- they are in, so a skilled one is not pulled off to haul.
M["units.set_dedicated"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local uid, ue = util.integer(args.unit_id, 'unit_id', { min = 0 }); if not uid then return nil, ue end
    local u = util.unit_by_id(uid)
    if not u then return nil, 'no unit with id ' .. uid end
    if not dfhack.units.isCitizen(u) then return nil, 'unit ' .. uid .. ' is not a citizen' end
    local enable, ene = util.bool_arg(args.enabled, 'enabled', true)
    if enable == nil then return nil, ene end
    local vec = work_details_vec()
    if not vec then return nil, 'work details unavailable' end
    local mine, names, everybody = {}, {}, {}
    for i = 0, #vec - 1 do
        local wd, assigned = vec[i], false
        for j = 0, #wd.assigned_units - 1 do assigned = assigned or wd.assigned_units[j] == uid end
        local mode = tostring(df.work_detail_mode[wd.flags.mode])
        if assigned and mode ~= 'NobodyDoesThis' then names[#names + 1] = util.utf8(tostring(wd.name)) end
        for labor, v in pairs(wd.allowed_labors) do
            if v == true then
                if assigned and mode ~= 'NobodyDoesThis' then mine[labor] = true end
                if mode == 'EverybodyDoesThis' then everybody[labor] = true end
            end
        end
    end
    if enable and #names == 0 then
        return nil, 'unit ' .. uid .. ' is in no work detail, so dedicated they would do nothing: '
            .. 'units.assign_work_detail first'
    end
    u.flags4.only_do_assigned_jobs = enable
    local on, off = {}, {}
    for i = 0, #u.status.labors - 1 do
        local name = df.unit_labor[i]
        if name then
            -- dedicated: only the details' labors; released: what everybody does comes back
            local want = u.status.labors[i]
            if enable then want = mine[name] == true or mine[i] == true
            elseif everybody[name] or everybody[i] then want = true end
            if want ~= u.status.labors[i] then
                u.status.labors[i] = want
                local list = want and on or off
                list[#list + 1] = name
                if name == 'MINE' or name == 'CUTWOOD' or name == 'HUNT' then
                    df.global.plotinfo.equipment.update.weapon = true
                    u.uniform.pickup_flags.update = true
                end
            end
        end
    end
    return { unit_id = uid, name = util.unit_name(u), dedicated = enable, work_details = names,
             labors_enabled = on, labors_disabled = off }
end

local function work_detail_brief(wd)
    local allowed = {}
    pcall(function()
        for k, v in pairs(wd.allowed_labors) do
            if v == true then allowed[#allowed + 1] = tostring(k) end
        end
    end)
    table.sort(allowed)
    local units = {}
    for i = 0, #wd.assigned_units - 1 do units[#units + 1] = wd.assigned_units[i] end
    local mode = nil
    pcall(function() mode = tostring(df.work_detail_mode[wd.flags.mode] or wd.flags.mode) end)
    return {
        name = wd.name and util.utf8(tostring(wd.name)) or nil,
        mode = mode,
        assigned_units = units,
        allowed_labors = allowed,
    }
end

M["units.work_details"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local vec = work_details_vec()
    if not vec then return nil, 'work details unavailable' end
    local out = {}
    for i = 0, #vec - 1 do
        local b = work_detail_brief(vec[i])
        b.index = i
        out[#out + 1] = b
    end
    return { count = #out, work_details = out }
end

-- Add or remove a citizen on a work detail (the Work Details tab). The detail's
-- unit list is kept sorted, and the game only applies its labors when the screen
-- does it, so enabling sets them on the unit here.
M["units.assign_work_detail"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local vec = work_details_vec()
    if not vec then return nil, 'work details unavailable' end
    local detail_arg = args.detail or args.work_detail or args.name
    if detail_arg == nil then return nil, 'detail (work detail name or index) is required' end
    local wd, wd_index = nil, nil
    local as_num = tonumber(detail_arg)
    if as_num and as_num == math.floor(as_num) and as_num >= 0 and as_num < #vec then
        wd_index = as_num
        wd = vec[as_num]
    else
        local want = tostring(detail_arg):lower()
        for i = 0, #vec - 1 do
            local nm = vec[i].name and util.utf8(tostring(vec[i].name)):lower() or ''
            if nm == want then wd = vec[i]; wd_index = i; break end
        end
    end
    if not wd then return nil, 'no work detail named/indexed ' .. tostring(detail_arg) end
    local uid, ue = util.integer(args.unit_id, 'unit_id', { min = 0 }); if not uid then return nil, ue end
    local u = util.unit_by_id(uid)
    if not u then return nil, 'no unit with id ' .. uid end
    if not dfhack.units.isCitizen(u) then
        return nil, 'unit ' .. uid .. ' is not a citizen; only citizens can be assigned to work details'
    end
    local enable, ene = util.bool_arg(args.enabled, 'enabled', true)
    if enable == nil then return nil, ene end
    local before = {}
    local seen, ids = {}, {}
    for i = 0, #wd.assigned_units - 1 do
        local v = wd.assigned_units[i]
        before[#before + 1] = v
        if not seen[v] and (enable or v ~= uid) then
            seen[v] = true
            ids[#ids + 1] = v
        end
    end
    if enable and not seen[uid] then
        seen[uid] = true
        ids[#ids + 1] = uid
    end
    -- DF uses binary search on work_detail.assigned_units; must remain strictly sorted.
    table.sort(ids)
    wd.assigned_units:resize(#ids)
    for i = 1, #ids do wd.assigned_units[i - 1] = ids[i] end
    local labors_changed = {}
    if enable then
        for k, v in pairs(wd.allowed_labors) do
            if v == true and u.status.labors[k] ~= true then
                u.status.labors[k] = true
                labors_changed[#labors_changed + 1] = tostring(k)
            end
        end
    end
    local labors_disabled
    if not enable and tostring(df.work_detail_mode[wd.flags.mode]) == 'OnlySelectedDoesThis' then
        labors_disabled = withdraw(detail_labors(wd), { uid })
    end
    local after = {}
    for i = 0, #wd.assigned_units - 1 do after[#after + 1] = wd.assigned_units[i] end
    local tool_labors = {}
    for _, name in ipairs({ 'MINE', 'CUTWOOD', 'HUNT' }) do
        local lv = df.unit_labor[name]
        if lv and wd.allowed_labors[lv] == true then tool_labors[#tool_labors + 1] = name end
    end
    -- Picks and axes are handed out by the equipment pass the Work Details screen asks for:
    -- ask for it on joining (to claim one) and on leaving (to give it back).
    if #tool_labors > 0 then
        df.global.plotinfo.equipment.update.weapon = true
        u.uniform.pickup_flags.update = true
    end
    return {
        detail = wd.name and util.utf8(tostring(wd.name)) or nil,
        index = wd_index,
        mode = (function() local m; pcall(function() m = tostring(df.work_detail_mode[wd.flags.mode] or wd.flags.mode) end); return m end)(),
        unit_id = uid,
        enabled = enable,
        before = before,
        after = after,
        labors_enabled = labors_changed,
        labors_disabled = labors_disabled,
        tool_labors = #tool_labors > 0 and tool_labors or nil,
    }
end

M["units.labor_snapshot"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local out = {}
    local units = df.global.world.units.active
    for i = 0, #units - 1 do
        local u = units[i]
        if u and dfhack.units.isCitizen(u) and dfhack.units.isAlive(u) then
            local labors = {}
            for k, v in pairs(u.status.labors) do
                if v == true then labors[#labors + 1] = tostring(k) end
            end
            table.sort(labors)
            out[#out + 1] = { id = u.id, labors = labors }
        end
    end
    return { count = #out, units = out }
end

M["units.restore_labors"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local snap = args.snapshot or args.units
    if type(snap) ~= 'table' then return nil, 'snapshot (array of {id, labors}) is required' end
    if type(snap.units) == 'table' then snap = snap.units end
    local restored, missing = 0, {}
    for _, entry in ipairs(snap) do
        local u = df.unit.find(tonumber(entry.id))
        if not u then
            missing[#missing + 1] = entry.id
        else
            for k in pairs(u.status.labors) do u.status.labors[k] = false end
            for _, name in ipairs(entry.labors or {}) do
                local lv = df.unit_labor[name]
                if lv ~= nil then u.status.labors[lv] = true end
            end
            restored = restored + 1
        end
    end
    return { restored = restored, missing = #missing > 0 and missing or nil }
end

---------------------------------------------------------------- animals

local trainable

local function training_of(id)
    for _, a in ipairs(df.global.plotinfo.training.training_assignments) do
        if a.animal_id == id then
            return a.flags.train_war and 'war' or a.flags.train_hunt and 'hunting' or 'taming'
        end
    end
end

local function can_train(u, kind)
    local caste = dfhack.units.getCasteRaw(u)
    local flag = kind == 'war' and 'TRAINABLE_WAR' or 'TRAINABLE_HUNTING'
    return caste ~= nil and caste.flags[flag] == true and dfhack.units.isAdult(u)
        and not dfhack.units.isWar(u) and not dfhack.units.isHunter(u)
end

function trainable(u)
    local out = {}
    for _, kind in ipairs({ 'war', 'hunting' }) do
        if can_train(u, kind) then out[#out + 1] = kind end
    end
    return #out > 0 and out or nil
end

local function can_geld(u)
    return dfhack.units.isMale(u) and not dfhack.units.isGelded(u) and dfhack.units.isGeldable(u)
end

-- Tame fort animals named by unit_id or unit_ids, all checked before any is touched.
local function named_animals(args, check)
    local ids = args.unit_ids or { args.unit_id }
    if type(ids) ~= 'table' or #ids == 0 then return nil, 'give unit_id, or unit_ids as a list' end
    local out = {}
    for _, v in ipairs(ids) do
        local id, e = util.integer(v, 'unit_id', { min = 0 }); if not id then return nil, e end
        local u = util.unit_by_id(id)
        if not u or not util.is_fort_animal(u) then return nil, ('unit %d is not an animal of this fort'):format(id) end
        if not dfhack.units.isTame(u) then return nil, ('unit %d is not tame'):format(id) end
        local why = check and check(u)
        if why then return nil, ('unit %d %s'):format(id, why) end
        out[#out + 1] = u
    end
    return out
end

local function ids_of(units)
    local out = {}
    for _, u in ipairs(units) do out[#out + 1] = u.id end
    return out
end

local function animal_row(u)
    local is = dfhack.units
    return {
        id = u.id, species = util.utf8(is.getRaceReadableName(u)),
        sex = is.isFemale(u) and 'female' or is.isMale(u) and 'male' or 'none',
        age = math.floor(is.getAge(u)), adult = is.isAdult(u), tame = is.isTame(u),
        pet = u.relationship_ids.PetOwner ~= -1 or nil,
        caged = u.flags1.caged or nil,
        uses = util.animal_uses(u),
        slaughter = u.flags2.slaughter or nil,
        geld = u.flags3.marked_for_gelding or nil,
        adoption = u.flags3.available_for_adoption or nil,
        training = training_of(u.id),
        trainable = trainable(u),
        pasture = util.pasture_of(u),
        pos = { x = u.pos.x, y = u.pos.y, z = u.pos.z },
    }
end

M["units.animals"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local rows, kinds = {}, {}
    for _, u in ipairs(df.global.world.units.active) do
        if util.is_fort_animal(u) then
            local r = animal_row(u)
            rows[#rows + 1] = r
            local k = kinds[r.species] or { male = 0, female = 0, young = 0 }
            kinds[r.species] = k
            local key = not r.adult and 'young' or r.sex
            k[key] = (k[key] or 0) + 1
        end
    end
    table.sort(rows, function(a, b) return a.species < b.species or (a.species == b.species and a.id < b.id) end)
    return { count = #rows, by_species = kinds, animals = rows }
end

M["units.set_slaughter"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local enabled, ee = util.bool_arg(args.enabled, 'enabled', true)
    if enabled == nil then return nil, ee end
    local ids = args.unit_ids or { args.unit_id }
    if type(ids) ~= 'table' or #ids == 0 then return nil, 'give unit_id, or unit_ids as a list' end
    local units = {}
    for _, v in ipairs(ids) do
        local id, e = util.integer(v, 'unit_id', { min = 0 }); if not id then return nil, e end
        local u = util.unit_by_id(id)
        if not u or not util.is_fort_animal(u) then return nil, ('unit %d is not an animal of this fort'):format(id) end
        if enabled and not dfhack.units.isTame(u) then return nil, ('unit %d is not tame'):format(id) end
        if enabled and u.relationship_ids.PetOwner ~= -1 then
            return nil, ('unit %d is someone\'s pet and cannot be slaughtered'):format(id)
        end
        units[#units + 1] = u
    end
    local marked = {}
    for _, u in ipairs(units) do
        u.flags2.slaughter = enabled
        marked[#marked + 1] = u.id
    end
    local butchers = 0
    for _, b in ipairs(df.global.world.buildings.other.WORKSHOP_ANY) do
        if b:getType() == df.building_type.Workshop and b:getSubtype() == df.workshop_type.Butchers
            and b:getBuildStage() >= b:getMaxBuildStage() then butchers = butchers + 1 end
    end
    if enabled and butchers == 0 then ctx.warn('there is no finished Butchers workshop: build.workshop type=Butchers') end
    return { unit_ids = marked, slaughter = enabled }
end

M["units.set_gelding"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local enabled, ee = util.bool_arg(args.enabled, 'enabled', true)
    if enabled == nil then return nil, ee end
    local units, e = named_animals(args, function(u)
        if enabled and not can_geld(u) then return 'cannot be gelded (female, already gelded, or nothing to geld)' end
    end)
    if not units then return nil, e end
    for _, u in ipairs(units) do u.flags3.marked_for_gelding = enabled end
    return { unit_ids = ids_of(units), geld = enabled }
end

M["units.set_adoption"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local enabled, ee = util.bool_arg(args.enabled, 'enabled', true)
    if enabled == nil then return nil, ee end
    local units, e = named_animals(args, function(u)
        if enabled and u.relationship_ids.PetOwner ~= -1 then return 'is already someone\'s pet' end
    end)
    if not units then return nil, e end
    for _, u in ipairs(units) do u.flags3.available_for_adoption = enabled end
    return { unit_ids = ids_of(units), adoption = enabled }
end

M["units.set_training"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local kind = tostring(args.train or ''):lower()
    if kind ~= 'war' and kind ~= 'hunting' and kind ~= 'none' then return nil, 'train must be war, hunting or none' end
    local units, e = named_animals(args, function(u)
        if kind ~= 'none' and not can_train(u, kind) then
            return 'cannot be trained for ' .. kind .. ' (species, too young, or already war or hunting trained)'
        end
    end)
    if not units then return nil, e end
    local list = df.global.plotinfo.training.training_assignments
    for _, u in ipairs(units) do
        local found
        for i = 0, #list - 1 do
            if list[i].animal_id == u.id then found = i end
        end
        if kind == 'none' then
            local a = found and list[found]
            if a and (a.flags.train_war or a.flags.train_hunt) then
                list:erase(found)
                a:delete()
            end
        else
            local a = found and list[found]
            if not a then
                a = df.training_assignment:new()
                a.animal_id, a.trainer_id = u.id, -1
                a.flags.any_trainer = true
                utils.insert_sorted(list, a, 'animal_id')
            end
            a.flags.train_war, a.flags.train_hunt = kind == 'war', kind == 'hunting'
        end
    end
    return { unit_ids = ids_of(units), train = kind }
end

-- Labor ids from labors= (a name or a list), or an error naming the bad one.
local function labor_ids(labors)
    if type(labors) == 'string' then labors = { labors } end
    if type(labors) ~= 'table' or #labors == 0 then return nil, 'labors must be a labor name or a list of them' end
    local out = {}
    for _, name in ipairs(labors) do
        local lv, lname = labor_value(name)
        if not lv then return nil, lname end
        out[lv] = true
    end
    return out
end

-- Custom work details, as the Work Details tab's new, edit and delete buttons do.
M["units.create_work_detail"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local name = args.name
    if type(name) ~= 'string' or not name:match('%S') then return nil, 'name is required' end
    local vec = work_details_vec()
    if not vec then return nil, 'work details unavailable' end
    if find_work_detail(name) or tonumber(name) then return nil, 'pick another name: ' .. name .. ' is taken or a number' end
    local want, e = labor_ids(args.labors)
    if not want then return nil, e end
    local custom = 0
    for i = 0, #vec - 1 do
        if not vec[i].flags.no_modify then custom = custom + 1 end
    end
    local wd = df.work_detail:new()
    wd.name = dfhack.utf2df(name)
    for lv in pairs(want) do wd.allowed_labors[lv] = true end
    wd.flags.mode = df.work_detail_mode.OnlySelectedDoesThis
    wd.icon = df.work_detail_icon_type.CUSTOM_1 + custom % 8
    vec:insert('#', wd)
    local out = work_detail_brief(wd)
    out.index = #vec - 1
    return out
end

local function custom_detail(args)
    local detail = args.detail or args.work_detail or args.name
    if detail == nil then return nil, 'detail (work detail name or index) is required' end
    local wd, index = find_work_detail(detail)
    if not wd then return nil, index end
    if wd.flags.no_modify then return nil, util.utf8(wd.name) .. ' is built in; the game does not let it be edited' end
    return wd, index
end

local function members(wd)
    local out = {}
    for i = 0, #wd.assigned_units - 1 do out[#out + 1] = wd.assigned_units[i] end
    return out
end

M["units.set_work_detail_labors"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local wd, index = custom_detail(args)
    if not wd then return nil, index end
    local want, e = labor_ids(args.labors)
    if not want then return nil, e end
    local dropped = detail_labors(wd)
    for lv in pairs(want) do dropped[lv] = nil end
    for i = 0, #wd.allowed_labors - 1 do wd.allowed_labors[i] = want[i] == true end
    local ids = members(wd)
    local mode = tostring(df.work_detail_mode[wd.flags.mode])
    if mode ~= 'NobodyDoesThis' then
        for _, id in ipairs(ids) do
            local u = util.unit_by_id(id)
            if u then for lv in pairs(want) do set_one(u, lv, true) end end
        end
    end
    local out = work_detail_brief(wd)
    out.index = index
    out.labors_disabled = withdraw(dropped, ids)
    return out
end

M["units.delete_work_detail"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local wd, index = custom_detail(args)
    if not wd then return nil, index end
    local vec = work_details_vec()
    local labors, ids, name = detail_labors(wd), members(wd), util.utf8(wd.name)
    -- a specialized dwarf with no other detail would be left with no work at all
    for _, id in ipairs(ids) do
        local u = util.unit_by_id(id)
        local other = false
        for i = 0, #vec - 1 do
            if i ~= index then
                for _, v in ipairs(vec[i].assigned_units) do other = other or v == id end
            end
        end
        if u and u.flags4.only_do_assigned_jobs and not other then
            return nil, ('unit %d is specialized in only this detail: units.set_dedicated unit_id=%d enabled=false first'):format(id, id)
        end
    end
    vec:erase(index)
    wd:delete()
    return { deleted = name, units = ids, labors_disabled = withdraw(labors, ids) }
end

M._meta = {
    ["units.create_work_detail"] = { read = false, description = "Make a custom work detail (only assigned dwarves do it), e.g. name=Smiths labors=[\"FORGE_WEAPON\",\"FORGE_ARMOR\"]; then units.assign_work_detail, and units.set_dedicated to specialize", params = { "name", "labors" } },
    ["units.set_work_detail_labors"] = { read = false, description = "Replace a custom work detail's labors; its dwarves gain and lose them", params = { "detail", "labors" } },
    ["units.delete_work_detail"] = { read = false, description = "Delete a custom work detail", params = { "detail" } },
    ["units.set_gelding"] = { read = false, description = "Mark male animals to be gelded (or unmark): gelded animals do not breed", params = { "unit_id or unit_ids", "enabled=true" } },
    ["units.set_adoption"] = { read = false, description = "Offer tame animals for dwarves to adopt as pets (pets can never be slaughtered)", params = { "unit_id or unit_ids", "enabled=true" } },
    ["units.set_training"] = { read = false, description = "Assign animals to war or hunting training (any trainer); train=none cancels. Needs a dwarf with the Animal Training labor", params = { "unit_id or unit_ids", "train=war|hunting|none" } },
    ["units.animals"] = { read = true, description = "The fort's animals: species, sex, age, pet, uses (grazer, milk, eggs, war), slaughter mark and pasture, with counts by species", params = {} },
    ["units.set_slaughter"] = { read = false, description = "Mark tame animals for slaughter, or unmark them (pets cannot be)", params = { "unit_id or unit_ids", "enabled=true" } },
    ["units.roster"] = { read = true, description = "One row per adult citizen: top skills and levels, enabled labors (labors_off instead when most are on; hauling only counted), squad, noble posts, idle. skill= takes a skill or labor name and lists only those who have it, best first", params = { "skill", "idle" } },
    ["units.suggest_labors"] = { read = true, description = "Labor gaps to consider: essential work no adult has enabled, and skills whose best dwarf has the labor off. Changes nothing", params = {} },
    ["units.list"] = { read = true, description = "List citizens or all units with filters", params = { "citizens", "alive", "labor", "name", "profession", "limit" } },
    ["units.detail"] = { read = true, description = "Unit details, enabled labors, position, mood, squad", params = { "id" } },
    ["units.set_labor"] = { read = false, description = "Enable/disable labors on one unit; pass labors=\"all\" or all=true to toggle every labor (e.g. clear a manager's labors). NOTE: labors governed by work details with mode OnlySelectedDoesThis (e.g. Mining/Miners) also require membership in that work detail.", params = { "id", "labors", "enabled", "all" } },
    ["units.work_details"] = { read = true, description = "List work details (e.g. Miners, Woodcutters, Haulers) with mode, assigned unit ids, and allowed labors", params = {} },
    ["units.set_dedicated"] = { read = false, description = "Lock a dwarf to the work details they are in (the game's 'specialized' setting), so a skilled one is not pulled off to haul; enabled=false releases", params = { "unit_id", "enabled" } },
    ["units.assign_work_detail"] = { read = false, description = "Add/remove a citizen to/from a work detail (e.g. add a miner to Miners), enabling its labors when adding. For Miners, Woodcutters and Hunters the dwarf then claims or gives back the tool", params = { "detail", "work_detail", "unit_id", "enabled", "name" } },
    ["units.labor_snapshot"] = { read = true, description = "Return every living citizen's enabled labors as a snapshot for units.restore_labors", params = {} },
    ["units.restore_labors"] = { read = false, description = "Restore enabled labors from a units.labor_snapshot result (used after game UI actions that reset all labor matrices)", params = { "snapshot", "units" } },
    ["units.set_work_detail_mode"] = { read = false, description = "Change a work detail's mode (EverybodyDoesThis/OnlySelectedDoesThis/NobodyDoesThis) like the labor-screen pickaxe icon; does not enable all unmanaged labors (does not call setAutomaticProfessions)", params = { "detail", "work_detail", "mode", "name" } },
    ["units.apply_preset"] = { read = false, description = "Apply a labor preset to citizens (add or replace mode). Non-military presets keep BUILD_CONSTRUCTION enabled so construction/deconstruction jobs do not stall.", params = { "preset", "unit_ids", "replace" } },
    ["units.profile"] = { read = true, description = "Inspect a unit's personality traits, values/beliefs, needs, preferences, stress and attributes (for military/labor fit judgment)", params = { "id" } },
}

return M
