-- Direct workshop task queueing using DFHack's own job definitions
-- (dfhack.workshops.getJobs), including the correct job_item filters for each
-- recipe so production does not bypass materials or tools.
local util = require('dfctl.util')
local M = {}

local function craft_special_defs(b)
    if b:getType() ~= df.building_type.Workshop then return {} end
    local st = b:getSubtype()
    if st == df.workshop_type.Craftsdwarfs then
        return {
            {
                name = 'make rock crafts',
                items = { {
                    item_type = df.item_type.BOULDER, item_subtype = -1,
                    mat_type = 0, mat_index = -1, quantity = 1,
                    vector_id = df.job_item_vector_id.BOULDER,
                    flags2 = { non_economic = true },
                    flags3 = { hard = true },
                } },
                job_fields = {
                    job_type = df.job_type.MakeCrafts,
                    mat_type = 0,
                    material_category = { stone = true },
                },
            },
        }
    end
    return {}
end

-- DFHack's recipe list has nothing for the clothier's shop, so its menu is spelled
-- out here: every garment in each of cloth, silk and yarn. The subtype numbers are
-- the game's item subtypes for vanilla clothing.
local function clothier_defs(b)
    if b:getType() ~= df.building_type.Workshop
        or b:getSubtype() ~= df.workshop_type.Clothiers then
        return {}
    end
    -- DFHack 53.18-r1 has no Clothiers entry in dfhack.workshops.getJobs, so
    -- build the same direct-job definitions the Clothier's Shop menu offers:
    -- cloth/silk/yarn material categories feed CLOTH item filters; armor-like
    -- clothing uses MakeArmor/MakeHelm/MakePants/MakeGloves/MakeShoes with
    -- the matching itemdef subtype, while bag/rope use ConstructBag/MakeChain.
    local mats = {
        { key = 'cloth', label = 'cloth' },
        { key = 'silk',  label = 'silk' },
        { key = 'yarn',  label = 'yarn' },
    }
    local items = {
        { label = 'bag',           kind = 'bag' },
        { label = 'cap',           kind = 'helm',    subtype = 1 },
        { label = 'cloak',         kind = 'armor',   subtype = 5 },
        { label = 'coat',          kind = 'armor',   subtype = 3 },
        { label = 'dress',         kind = 'armor',   subtype = 10 },
        { label = 'hood',          kind = 'helm',    subtype = 2 },
        { label = 'loincloth',     kind = 'pants',   subtype = 3 },
        { label = 'robe',          kind = 'armor',   subtype = 11 },
        { label = 'rope',          kind = 'rope' },
        { label = 'shirt',         kind = 'armor',   subtype = 4 },
        { label = 'trousers',      kind = 'pants',   subtype = 0 },
        { label = 'tunic',         kind = 'armor',   subtype = 6 },
        { label = 'vest',          kind = 'armor',   subtype = 9 },
        { label = 'pair of %s gloves',  kind = 'gloves',  subtype = 1, plural = true },
        { label = 'pair of %s mittens', kind = 'gloves',  subtype = 2, plural = true },
        { label = 'pair of %s shoes',   kind = 'shoes',   subtype = 0, plural = true },
        { label = 'pair of %s socks',   kind = 'shoes',   subtype = 5, plural = true },
    }
    local kind_job = {
        armor = df.job_type.MakeArmor,
        helm = df.job_type.MakeHelm,
        pants = df.job_type.MakePants,
        gloves = df.job_type.MakeGloves,
        shoes = df.job_type.MakeShoes,
        bag = df.job_type.ConstructBag,
        rope = df.job_type.MakeChain,
    }
    local cloth_item = {
        item_type = df.item_type.CLOTH,
        item_subtype = -1,
        mat_type = -1,
        mat_index = -1,
        quantity = 10000,
        min_dimension = 10000,
        vector_id = df.job_item_vector_id.CLOTH,
    }
    local defs = {}
    for _, mat in ipairs(mats) do
        for _, item in ipairs(items) do
            local label = item.plural and string.format(item.label, mat.label) or (mat.label .. ' ' .. item.label)
            local jf = {
                job_type = kind_job[item.kind],
                material_category = { [mat.key] = true },
            }
            if item.subtype then jf.item_subtype = item.subtype end
            defs[#defs + 1] = {
                name = 'Make ' .. label,
                items = { cloth_item },
                job_fields = jf,
            }
        end
        defs[#defs + 1] = {
            name = 'Sew ' .. mat.label .. ' image',
            items = {
                {
                    item_type = -1, item_subtype = -1, mat_type = -1, mat_index = -1,
                    quantity = 1, vector_id = df.job_item_vector_id.IN_PLAY,
                    flags1 = { empty = true }, flags2 = { sewn_imageless = true },
                },
                cloth_item,
            },
            job_fields = {
                job_type = df.job_type.SewImage,
                material_category = { [mat.key] = true },
            },
        }
    end
    return defs
end

local function plain_workshop_defs(b)
    -- DFHack 53.18-r1's workshop table omits these native jobs (it only lists
    -- raw custom reactions for these workshops).
    if b:getType() ~= df.building_type.Workshop then return {} end
    local st = b:getSubtype()
    if st == df.workshop_type.Farmers then
        return {
            {
                name = 'process plants',
                items = { { item_type = df.item_type.PLANT, quantity = 1,
                    vector_id = df.job_item_vector_id.PLANT, flags1 = { unrotten = true } } },
                job_fields = { job_type = df.job_type.ProcessPlants },
            },
        }
    elseif st == df.workshop_type.Ashery then
        return {
            {
                name = 'make lye',
                items = {
                    { item_type = df.item_type.BAR, item_subtype = -1, quantity = 1,
                      mat_type = df.builtin_mats.ASH or 9, mat_index = -1,
                      vector_id = df.job_item_vector_id.BAR },
                    { item_type = df.item_type.BUCKET, item_subtype = -1, quantity = 1,
                      vector_id = df.job_item_vector_id.BUCKET, flags1 = { empty = true } },
                },
                job_fields = { job_type = df.job_type.MakeLye },
            },
        }
    end
    return {}
end

local function patch_known_defs(b, defs)
    -- DFHack leaves "non-economic" off the Mason's and Mechanic's stone filters
    -- (commented out in workshops.lua), so their jobs would use up ore, fuel and
    -- flux that the Stone use screen restricts.
    local st = b:getType() == df.building_type.Workshop and b:getSubtype()
    if st == df.workshop_type.Masons or st == df.workshop_type.Mechanics then
        for _, d in pairs(defs) do
            for _, f in ipairs(d.items or {}) do
                if f.item_type == df.item_type.BOULDER then
                    local flags2 = { non_economic = true }
                    for k, v in pairs(f.flags2 or {}) do flags2[k] = v end
                    f.flags2 = flags2
                end
            end
        end
    end
    -- DFHack 53.18-r1 workshops.lua names the mechanism item type
    -- df.item_type.MECHANISM (nil; the real enum is TRAPPARTS), leaving that
    -- filter unconstrained so any item could satisfy the traction bench job.
    if b:getType() == df.building_type.Workshop
        and b:getSubtype() == df.workshop_type.Mechanics then
        for _, d in pairs(defs) do
            if d.name == 'construct traction bench' and type(d.items) == 'table' then
                local f = d.items[2]
                if f and (f.item_type == nil or f.item_type < 0) and df.item_type.TRAPPARTS then
                    f.item_type = df.item_type.TRAPPARTS
                    if not f.vector_id or f.vector_id == 0 then
                        f.vector_id = df.job_item_vector_id.TRAPPARTS
                    end
                end
            end
        end
    end
end

-- Jobs DFHack's table lacks for glass, husbandry and archery. Each job's items are
-- what the game itself attaches when a manager order creates it.
local function body_part(flag)
    return { item_type = -1, quantity = 1, vector_id = df.job_item_vector_id.ANY_REFUSE,
        flags1 = { unrotten = true }, flags2 = { body_part = true, [flag] = true } }
end

local function glass_defs(b)
    if b:getType() ~= df.building_type.Furnace then return {} end
    local st = b:getSubtype()
    local magma = st == df.furnace_type.MagmaGlassFurnace
    if st ~= df.furnace_type.GlassFurnace and not magma then return {} end
    local sand = { item_type = -1, quantity = 1, vector_id = df.job_item_vector_id.ANY_GLASSABLE,
        flags1 = { sand_bearing = true } }
    local pearlash = { item_type = df.item_type.BAR, mat_type = df.builtin_mats.PEARLASH,
        quantity = 1, vector_id = df.job_item_vector_id.BAR }
    local crystal = { item_type = df.item_type.ROUGH, quantity = 1,
        vector_id = df.job_item_vector_id.ROUGH, flags2 = { glass_making = true } }
    local fuel = { item_type = df.item_type.BAR, mat_type = df.builtin_mats.COAL,
        quantity = 1, vector_id = df.job_item_vector_id.BAR }
    local raws = df.global.world.raws.itemdefs
    local function subtype(list, id)
        for i = 0, #list - 1 do if list[i].id == id then return i end end
    end
    local things = {
        { 'blocks', 'ConstructBlocks' }, { 'door', 'ConstructDoor' }, { 'table', 'ConstructTable' },
        { 'throne', 'ConstructThrone' }, { 'chest', 'ConstructChest' }, { 'cabinet', 'ConstructCabinet' },
        { 'coffin', 'ConstructCoffin' }, { 'statue', 'ConstructStatue' },
        { 'hatch cover', 'ConstructHatchCover' }, { 'floodgate', 'ConstructFloodgate' },
        { 'grate', 'ConstructGrate' }, { 'weapon rack', 'ConstructWeaponRack' },
        { 'armor stand', 'ConstructArmorStand' }, { 'window', 'MakeWindow' }, { 'goblet', 'MakeGoblet' },
        { 'cage', 'MakeCage' },
        { 'large pot', 'MakeTool', subtype(raws.tools, 'ITEM_TOOL_LARGE_POT') },
        { 'nest box', 'MakeTool', subtype(raws.tools, 'ITEM_TOOL_NEST_BOX') },
        { 'hive', 'MakeTool', subtype(raws.tools, 'ITEM_TOOL_HIVE') },
        { 'serrated disc', 'MakeTrapComponent', subtype(raws.trapcomps, 'ITEM_TRAPCOMP_LARGESERRATEDDISC') },
        { 'corkscrew', 'MakeTrapComponent', subtype(raws.trapcomps, 'ITEM_TRAPCOMP_ENORMOUSCORKSCREW') },
    }
    local defs = {}
    for _, glass in ipairs({
        { 'green', 'GLASS_GREEN', { sand } },
        { 'clear', 'GLASS_CLEAR', { sand, pearlash } },
        { 'crystal', 'GLASS_CRYSTAL', { pearlash, crystal } },
    }) do
        local color, token, items = glass[1], glass[2], { table.unpack(glass[3]) }
        if not magma then items[#items + 1] = fuel end
        local function add(name, job_type, sub)
            defs[#defs + 1] = { name = ('make %s glass %s'):format(color, name), items = items,
                job_fields = { job_type = df.job_type[job_type], item_subtype = sub,
                    mat_type = df.builtin_mats[token] } }
        end
        add('raw', 'MakeRawGlass')
        defs[#defs].name = ('make raw %s glass'):format(color)
        for _, t in ipairs(things) do
            if t[2] ~= 'MakeTool' and t[2] ~= 'MakeTrapComponent' or t[3] then add(t[1], t[2], t[3]) end
        end
    end
    return defs
end

local function husbandry_and_archery_defs(b)
    if b:getType() ~= df.building_type.Workshop then return {} end
    local st = b:getSubtype()
    local defs = {}
    local function add(name, items, job_fields)
        defs[#defs + 1] = { name = name, items = items, job_fields = job_fields }
    end
    local wood = { item_type = df.item_type.WOOD, quantity = 1, vector_id = df.job_item_vector_id.WOOD }
    local bone = body_part('bone')
    local civ = df.historical_entity.find(df.global.plotinfo.civ_id)
    local raws = df.global.world.raws.itemdefs
    if st == df.workshop_type.Jewelers then
        -- DFHack's list lacks it: ordinary stone cut to cabochons, for practice
        add('polish stones', { { item_type = df.item_type.BOULDER, mat_type = 0, quantity = 1,
            vector_id = df.job_item_vector_id.BOULDER, flags2 = { non_economic = true },
            flags3 = { hard = true } } },
            { job_type = df.job_type.PolishStones, mat_type = 0 })
    elseif st == df.workshop_type.Farmers then
        add('milk creature', {}, { job_type = df.job_type.MilkCreature })
        add('shear creature', {}, { job_type = df.job_type.ShearCreature })
        add('make cheese', { { item_type = -1, quantity = 1,
            vector_id = df.job_item_vector_id.ANY_COOKABLE, flags1 = { unrotten = true, milk = true } } },
            { job_type = df.job_type.MakeCheese })
        add('spin thread', { body_part('hair_wool') },
            { job_type = df.job_type.SpinThread, material_category = { yarn = true } })
    elseif st == df.workshop_type.Craftsdwarfs then
        for _, sub in ipairs(civ.resources.ammo_type) do
            local name = raws.ammo[sub].name_plural
            add('make wooden ' .. name, { wood }, { job_type = df.job_type.MakeAmmo,
                item_subtype = sub, material_category = { wood = true } })
            add('make bone ' .. name, { bone }, { job_type = df.job_type.MakeAmmo,
                item_subtype = sub, material_category = { bone = true } })
        end
        add('make bone crafts', { bone }, { job_type = df.job_type.MakeCrafts,
            material_category = { bone = true } })
        local stone = { item_type = df.item_type.BOULDER, mat_type = 0, quantity = 1,
            vector_id = df.job_item_vector_id.BOULDER, flags2 = { non_economic = true },
            flags3 = { hard = true } }
        for i = 0, #raws.tools - 1 do
            local id = raws.tools[i].id
            if id == 'ITEM_TOOL_NEST_BOX' or id == 'ITEM_TOOL_HIVE' then
                add('make rock ' .. raws.tools[i].name, { stone },
                    { job_type = df.job_type.MakeTool, item_subtype = i, mat_type = 0 })
                add('make wooden ' .. raws.tools[i].name, { wood },
                    { job_type = df.job_type.MakeTool, item_subtype = i, material_category = { wood = true } })
            end
        end
    elseif st == df.workshop_type.Bowyers then
        for _, sub in ipairs(civ.resources.weapon_type) do
            local weapon = raws.weapons[sub]
            if weapon.skill_ranged >= 0 then
                add('make wooden ' .. weapon.name, { wood }, { job_type = df.job_type.MakeWeapon,
                    item_subtype = sub, material_category = { wood = true } })
                add('make bone ' .. weapon.name, { bone }, { job_type = df.job_type.MakeWeapon,
                    item_subtype = sub, material_category = { bone = true } })
            end
        end
    end
    return defs
end

-- The game's "make wooden shield / training axe" tasks. DFHack's table has only
-- adventure-mode reactions of the same names, which need an edged tool.
local function carpenter_arms_defs(b)
    if b:getType() ~= df.building_type.Workshop
        or b:getSubtype() ~= df.workshop_type.Carpenters then
        return {}
    end
    local civ = df.historical_entity.find(df.global.plotinfo.civ_id)
    local raws = df.global.world.raws.itemdefs
    local log = { item_type = df.item_type.WOOD, quantity = 1,
        vector_id = df.job_item_vector_id.WOOD }
    local defs = {}
    local function add(job_type, subtype, name)
        defs[#defs + 1] = { name = 'make wooden ' .. name, items = { log },
            job_fields = { job_type = job_type, item_subtype = subtype,
                material_category = { wood = true } } }
    end
    for _, sub in ipairs(civ.resources.shield_type) do
        add(df.job_type.MakeShield, sub, raws.shields[sub].name)
    end
    for _, sub in ipairs(civ.resources.training_weapon_type) do
        add(df.job_type.MakeWeapon, sub, raws.weapons[sub].name)
    end
    -- two of a screw pump's parts, which DFHack's table lacks too
    add(df.job_type.MakePipeSection, -1, 'pipe section')
    for i = 0, #raws.trapcomps - 1 do
        if raws.trapcomps[i].id == 'ITEM_TRAPCOMP_ENORMOUSCORKSCREW' then
            defs[#defs + 1] = { name = 'make enormous wooden corkscrew', items = { log },
                job_fields = { job_type = df.job_type.MakeTrapComponent, item_subtype = i,
                    material_category = { wood = true } } }
        end
    end
    return defs
end

local function is_forge(b)
    if b:getType() ~= df.building_type.Workshop then return false end
    local st = b:getSubtype()
    return st == df.workshop_type.MetalsmithsForge or st == df.workshop_type.MagmaForge
end

-- Metals the fort has a bar of, by inorganic index.
local function metals_in_stock()
    local found, out = {}, {}
    for _, bar in ipairs(df.global.world.items.other.BAR) do
        local mi = bar.mat_index
        local f = bar.flags
        if bar.mat_type == 0 and not found[mi]
            and not (f.forbid or f.dump or f.trader or f.garbage_collect or f.removed) then
            local m = dfhack.matinfo.decode(0, mi)
            if m and m.material.flags.IS_METAL then
                found[mi] = true
                out[#out + 1] = { index = mi, flags = m.material.flags,
                    name = m.material.state_name.Solid }
            end
        end
    end
    return out
end

-- DFHack's table has no forge entry at all. Each metal the fort has bars of gets
-- the jobs that metal can make; the bars and fuel are what the game attaches when
-- a manager order creates the same job (150 is one bar).
local function forge_defs(b)
    if not is_forge(b) then return {} end
    local civ = df.historical_entity.find(df.global.plotinfo.civ_id)
    local res, raws = civ.resources, df.global.world.raws.itemdefs
    local magma = b:getSubtype() == df.workshop_type.MagmaForge
    local defs = {}
    for _, metal in ipairs(metals_in_stock()) do
        local function add(name, job_type, bars, subtype)
            local items = { { item_type = df.item_type.BAR, mat_type = 0, mat_index = metal.index,
                quantity = 150 * bars, min_dimension = 150, vector_id = df.job_item_vector_id.BAR } }
            if not magma then
                items[2] = { item_type = df.item_type.BAR, mat_type = df.builtin_mats.COAL,
                    quantity = 1, vector_id = df.job_item_vector_id.BAR }
            end
            defs[#defs + 1] = { name = ('make %s %s'):format(metal.name, name), items = items,
                job_fields = { job_type = df.job_type[job_type], item_subtype = subtype,
                    mat_type = 0, mat_index = metal.index } }
        end
        local flags = metal.flags
        for _, sub in ipairs(res.weapon_type) do
            local weapon = raws.weapons[sub]
            if weapon.skill_ranged >= 0 and flags.ITEMS_WEAPON_RANGED
                or weapon.skill_ranged < 0 and flags.ITEMS_WEAPON then
                add(weapon.name, 'MakeWeapon', 1, sub)
            end
        end
        if flags.ITEMS_DIGGER then
            for _, sub in ipairs(res.digger_type) do add(raws.weapons[sub].name, 'MakeWeapon', 1, sub) end
        end
        if flags.ITEMS_AMMO then
            for _, sub in ipairs(res.ammo_type) do add(raws.ammo[sub].name_plural, 'MakeAmmo', 1, sub) end
        end
        if flags.ITEMS_ARMOR then
            for _, kind in ipairs({
                { res.armor_type, raws.armor, 'MakeArmor' }, { res.helm_type, raws.helms, 'MakeHelm' },
                { res.gloves_type, raws.gloves, 'MakeGloves', true }, { res.pants_type, raws.pants, 'MakePants', true },
                { res.shoes_type, raws.shoes, 'MakeShoes', true },
            }) do
                local ids, list, job_type, pairs_of = table.unpack(kind)
                for _, sub in ipairs(ids) do
                    local def = list[sub]
                    if def.props.flags.METAL then
                        add(pairs_of and def.name_plural or def.name, job_type,
                            math.max(1, def.material_size // 3), sub)
                    end
                end
            end
            for _, sub in ipairs(res.shield_type) do add(raws.shields[sub].name, 'MakeShield', 1, sub) end
        end
        if flags.ITEMS_ANVIL then add('anvil', 'ForgeAnvil', 3) end
        if flags.ITEMS_HARD then
            for _, t in ipairs({
                { 'table', 'ConstructTable', 3 }, { 'throne', 'ConstructThrone', 3 }, { 'door', 'ConstructDoor', 3 },
                { 'chest', 'ConstructChest', 3 }, { 'cabinet', 'ConstructCabinet', 3 },
                { 'coffin', 'ConstructCoffin', 3 }, { 'statue', 'ConstructStatue', 3 },
                { 'bin', 'ConstructBin', 3 }, { 'barrel', 'MakeBarrel', 3 }, { 'grate', 'ConstructGrate', 3 },
                { 'floodgate', 'ConstructFloodgate', 3 }, { 'hatch cover', 'ConstructHatchCover', 3 },
                { 'weapon rack', 'ConstructWeaponRack', 3 }, { 'armor stand', 'ConstructArmorStand', 3 },
                { 'cage', 'MakeCage', 3 }, { 'pipe section', 'MakePipeSection', 3 },
                { 'splint', 'ConstructSplint', 3 }, { 'crutch', 'ConstructCrutch', 3 },
                { 'blocks', 'ConstructBlocks', 1 }, { 'animal trap', 'MakeAnimalTrap', 1 },
                { 'bucket', 'MakeBucket', 1 }, { 'chain', 'MakeChain', 1 }, { 'crafts', 'MakeCrafts', 1 },
                { 'goblets', 'MakeGoblet', 1 }, { 'flask', 'MakeFlask', 1 }, { 'coins', 'MintCoins', 1 },
            }) do
                add(t[1], t[2], t[3])
            end
            for i = 0, #raws.tools - 1 do
                local id = raws.tools[i].id
                if id == 'ITEM_TOOL_NEST_BOX' or id == 'ITEM_TOOL_HIVE' or id == 'ITEM_TOOL_LARGE_POT' then
                    add(raws.tools[i].name, 'MakeTool', 1, i)
                end
            end
            for _, sub in ipairs(res.trapcomp_type) do add(raws.trapcomps[sub].name, 'MakeTrapComponent', 1, sub) end
        end
    end
    return defs
end

local NO_METAL = 'the forge lists jobs for metals the fort has a bar of, and there is none: smelt ore first'

local find_raw_reaction   -- defined with the other reaction helpers below

-- DFHack lists every reaction for a building, including ones this fort's menu
-- never shows (adventure-mode crafting, other civilizations' instruments).
local function drop_unpermitted_reactions(defs)
    local civ = df.historical_entity.find(df.global.plotinfo.civ_id)
    local permitted = {}
    for _, i in ipairs(civ.entity_raw.workshops.permitted_reaction_id) do permitted[i] = true end
    local out = {}
    for _, d in pairs(defs) do
        local reaction = find_raw_reaction(d.job_fields.reaction_name)
        if not reaction or permitted[reaction.index] then out[#out + 1] = d end
    end
    return out
end

local function job_defs_for(b)
    local ok, defs = pcall(function()
        return require('dfhack.workshops').getJobs(b:getType(), b:getSubtype(), b:getCustomType())
    end)
    if not ok then return nil, 'cannot load workshop job definitions: ' .. tostring(defs) end
    if not defs then return nil, 'no job definitions for this building type' end
    patch_known_defs(b, defs)
    defs = drop_unpermitted_reactions(defs)
    for _, d in ipairs(carpenter_arms_defs(b)) do
        defs[#defs + 1] = d
    end
    for _, d in ipairs(craft_special_defs(b)) do
        defs[#defs + 1] = d
    end
    for _, d in ipairs(clothier_defs(b)) do
        defs[#defs + 1] = d
    end
    for _, extra in ipairs({ plain_workshop_defs, glass_defs, husbandry_and_archery_defs, forge_defs }) do
        for _, d in ipairs(extra(b)) do
            defs[#defs + 1] = d
        end
    end
    return defs
end

local function def_job_type_name(def)
    local jt = def.job_fields and def.job_fields.job_type
    if not jt then return nil end
    return tostring(df.job_type[jt])
end

local function def_items_summary(def, defaults)
    local out = {}
    for _, f in ipairs(def.items or {}) do
        local parts = {}
        if f.item_type and f.item_type >= 0 then
            parts[#parts + 1] = tostring(df.item_type[f.item_type])
        end
        if f.vector_id and f.vector_id ~= 0 then
            parts[#parts + 1] = 'vec=' .. tostring(df.job_item_vector_id[f.vector_id] or f.vector_id)
        end
        local flags = {}
        for _, key in ipairs({ 'flags1', 'flags2', 'flags3' }) do
            if type(f[key]) == 'table' then
                for k, v in pairs(f[key]) do
                    if v == true then flags[#flags + 1] = k end
                end
            end
        end
        if #flags > 0 then parts[#parts + 1] = 'flags=' .. table.concat(flags, '+') end
        parts[#parts + 1] = 'qty=' .. tostring(f.quantity or 1)
        out[#out + 1] = table.concat(parts, ' ')
    end
    return out
end

-- A job asked of the wrong workshop: list what this one does, and where else in
-- the fort a job of that name is offered.
local function unknown_job(selector, b, defs)
    local names = {}
    for _, d in pairs(defs) do if d.name then names[#names + 1] = d.name end end
    table.sort(names)
    local msg = ('unknown job %q for this workshop; choices: %s'):format(tostring(selector), table.concat(names, ', '))
    local want = tostring(selector):lower():gsub('^make ', ''):gsub('^construct ', ''):gsub('^forge ', '')
    local elsewhere = {}
    for _, other in ipairs(df.global.world.buildings.all) do
        local t = other:getType()
        if other.id ~= b.id and (t == df.building_type.Workshop or t == df.building_type.Furnace) then
            for _, d in pairs(job_defs_for(other) or {}) do
                local name = d.name and d.name:lower()
                if name and #elsewhere < 8 and name:find(want, 1, true) then
                    elsewhere[#elsewhere + 1] = ('%q at building_id=%d'):format(util.utf8(d.name), other.id)
                end
            end
        end
    end
    if #elsewhere > 0 then msg = msg .. '. Offered elsewhere: ' .. table.concat(elsewhere, ', ') end
    return msg
end

local function find_workshop(id)
    local all = df.global.world.buildings.all
    for i = 0, #all - 1 do
        local b = all[i]
        if b and b.id == id then
            local t = b:getType()
            if t == df.building_type.Workshop or t == df.building_type.Furnace then return b end
            return nil, 'building is not a workshop/furnace: ' .. tostring(df.building_type[t])
        end
    end
    return nil, 'no building with id ' .. id
end

local function set_job_item_fields(ji, f)
    local scalar = {
        item_type = -1, item_subtype = -1, mat_type = -1, mat_index = -1,
        quantity = 1, vector_id = 0, metal_ore = -1, min_dimension = -1,
        has_tool_use = -1, reaction_class = '', has_material_reaction_product = '',
        reaction_id = -1, reagent_index = -1,
    }
    for k, default in pairs(scalar) do
        local v = f[k]
        if v == nil then v = default end
        pcall(function() ji[k] = v end)
    end
    for _, key in ipairs({ 'flags1', 'flags2', 'flags3', 'flags4', 'flags5' }) do
        local ft = f[key]
        if type(ft) == 'table' then
            for k, v in pairs(ft) do pcall(function() ji[key][k] = v end) end
        end
    end
    -- [CONTAINS:<reagent>] on a custom-reaction reagent is stored in the raw
    -- reaction, not copied by dfhack.workshops into its job definition.  A
    -- missing `contains` vector makes the game report "Needs 1 lye" even when
    -- the lye container is right there.
    if type(f.contains) == 'table' or (type(f.contains) == 'userdata' and f.contains) then
        for i = 0, #f.contains - 1 do
            pcall(function() ji.contains:insert('#', f.contains[i]) end)
        end
    end
end

local function make_job_item(f, raw_reaction)
    local ji = df.job_item:new()
    set_job_item_fields(ji, f)
    if raw_reaction then
        pcall(function() ji.reaction_id = raw_reaction.index end)
        if f.reagent_index and f.reagent_index >= 0 then
            local ok, reg = pcall(function() return raw_reaction.reagents[f.reagent_index] end)
            if ok and reg then
                local c = reg.contains
                if c then
                    for i = 0, #c - 1 do
                        pcall(function() ji.contains:insert('#', c[i]) end)
                    end
                end
            end
        end
    end
    return ji
end

-- Reagents referenced by another reagent's [CONTAINS:x] clause (e.g. the lye
-- inside a lye container) are represented by the container's `contains` vector,
-- not by a separate job item.  The game omits them when creating a reaction
-- job; including them makes it cancel with "Needs 1 lye".
local function contained_reagent_indices(raw_reaction)
    local out = {}
    if not raw_reaction then return out end
    local ok, reagents = pcall(function() return raw_reaction.reagents end)
    if not ok or not reagents then return out end
    for i = 0, #reagents - 1 do
        local reg = reagents[i]
        local c = reg and reg.contains
        if c then
            for j = 0, #c - 1 do out[c[j]] = true end
        end
    end
    return out
end

function find_raw_reaction(code)
    if not code or code == '' then return nil end
    local ok, r = pcall(function()
        local reactions = df.global.world.raws.reactions
        if not reactions then return nil end
        local list = reactions.reactions
        for i = 0, #list - 1 do
            if list[i] and list[i].code == code then return list[i] end
        end
    end)
    if ok then return r end
    return nil
end

local function workshop_reachable(b)
    local bx, by, bz
    pcall(function() bx, by, bz = b.centerx, b.centery, b.z end)
    if not bx then pcall(function() bx, by, bz = b.x1, b.y1, b.z end) end
    if bx and bz then
        return util.reachable_from_fort({ x = bx, y = by, z = bz })
    end
    return nil
end

local function filter_flag(f, name)
    for _, key in ipairs({ 'flags1', 'flags2', 'flags3', 'flags4', 'flags5' }) do
        if type(f[key]) == 'table' and f[key][name] == true then return true end
    end
    return false
end

local function is_container_type(t)
    return t == 'BARREL' or t == 'BIN' or t == 'BAG'
        or t == 'BUCKET' or t == 'CAGE' or t == 'BACKPACK' or t == 'QUIVER' or t == 'FLASK'
end

local function is_sand_bag(item)
    for _, inside in ipairs(dfhack.items.getContainedItems(item)) do
        if inside:getType() == df.item_type.POWDER_MISC then
            local m = dfhack.matinfo.decode(inside)
            if m and m.inorganic and m.inorganic.flags.SOIL_SAND then return true end
        end
    end
    return false
end

-- Would this item satisfy one material slot of a job? A job asks for materials with
-- a "job item" (ji): an item type or vector, subtype, material, and sets of flags
-- such as bone, empty or edged. f is that filter copied into plain Lua tables.
--
-- DFHack has matchers for this (dfhack.job.isSuitableItem/Material), but in this
-- version they misjudge or skip several flags, so the checks go:
--   1. demands the matcher can't judge without a job (sand, body parts, milk)
--   2. type, subtype and material
--   3. contents (empty, food storage) and tool uses
--   4. material flags, read from the item's own material
--   5. anything left is passed to DFHack's material matcher
local function item_matches_filter(item, f, ji)
    if item.flags.forbid or item.flags.dump or item.flags.in_job then return false end
    local itype = item:getType()
    local tname = tostring(df.item_type[itype])
    -- What DFHack's matcher can't judge without a job: decide on the item alone.
    if filter_flag(f, 'sand_bearing') then return tname == 'BAG' and is_sand_bag(item) end
    if filter_flag(f, 'body_part') then
        if tname ~= 'CORPSEPIECE' or item.flags.rotten then return false end
        local part = item.corpse_flags
        if filter_flag(f, 'bone') then return part.bone end
        return part.hair_wool or part.yarn
    end
    if filter_flag(f, 'milk') or filter_flag(f, 'glass_making') then
        local m = dfhack.matinfo.decode(item)
        if not m then return false end
        if filter_flag(f, 'milk') then
            return tname == 'LIQUID_MISC' and m.material.id == 'MILK' and not item.flags.rotten
        end
        return tname == 'ROUGH' and m.inorganic ~= nil and m.inorganic.id == 'CRYSTAL_ROCK'
    end
    -- A job item names either an item type, or a "vector" (a list the game keeps of
    -- one kind of item, e.g. all wood); map the common vectors back to types.
    if f.item_type and f.item_type >= 0 then
        if itype ~= f.item_type then return false end
    elseif f.vector_id and f.vector_id ~= 0 then
        local vn = tostring(df.job_item_vector_id[f.vector_id] or '')
        local vmap = { WOOD = 'WOOD', PLANT = 'PLANT', BOULDER = 'BOULDER', BAR = 'BAR',
            BLOCKS = 'BLOCKS', CLOTH = 'CLOTH', THREAD = 'THREAD', LEATHER = 'SKIN' }
        local want = vmap[vn]
        if want and tname ~= want then return false end
    end
    if f.item_subtype and f.item_subtype ~= -1 then
        local ok, sub = pcall(function() return item:getSubtype() end)
        if not ok or sub ~= f.item_subtype then return false end
    end
    -- Some item types (e.g. raw fish/vermin, certain tools) have no material
    -- fields. Read them defensively instead of indexing item.mat_type blindly.
    local mt, mi = nil, nil
    local ok_im = pcall(function() mt, mi = item.mat_type, item.mat_index end)
    if ok_im then
        pcall(function() mt, mi = item:getActualMaterial(), item:getActualMaterialIndex() end)
    end
    if f.mat_type and f.mat_type ~= -1 then
        if mt == nil or mt ~= f.mat_type then return false end
        if f.mat_index and f.mat_index ~= -1 and mi ~= f.mat_index then return false end
    end
    -- DFHack's matcher lets restricted stone through.
    if filter_flag(f, 'non_economic') and itype == df.item_type.BOULDER and mt == 0
        and df.global.plotinfo.economic_stone[mi] == 1 then return false end
    if filter_flag(f, 'unrotten') then
        local ok, rotten = pcall(function() return item.flags.rotten == true end)
        if ok and rotten then return false end
    end
    local container_cache = nil
    local function contained_count()
        if container_cache == nil then
            local ok, items = pcall(dfhack.items.getContainedItems, item)
            container_cache = (ok and type(items) == 'table') and #items or 0
        end
        return container_cache
    end
    if filter_flag(f, 'empty') then
        if not (is_container_type(tname) or util.is_food_container(item)) or contained_count() > 0 then return false end
    end
    if filter_flag(f, 'food_storage') then
        if not util.is_food_container(item) then return false end
    end
    if f.has_tool_use and f.has_tool_use ~= -1 then
        local ok, res = pcall(function() return item:hasToolUse(f.has_tool_use) end)
        if not ok or not res then return false end
    end
    -- Material flags need the actual item's material; DFHack's
    -- isSuitableItem(ji, type, subtype) instead uses whatever material is
    -- stored on the filter itself (usually -1/0), which rejected real stone
    -- boulders for "hard" boulders. Prefer isSuitableMaterial with the item's
    -- real material and handle a few flags DFHack 53.18-r1 either gets wrong
    -- for this version (plant on wood) or ignores (edged, wood, stone, ...).
    -- mt/mi are a material type and index; decoding them gives the material and its flags.
    local decoded = nil
    if mt ~= nil then
        local okmi, d = pcall(dfhack.matinfo.decode, mt, mi)
        if okmi then decoded = d end
    end
    local function mflag(name)
        if not decoded then return false end
        local ok, v = pcall(function() return decoded.material and decoded.material.flags[name] == true end)
        return ok and v or false
    end
    if filter_flag(f, 'plant') then
        local okp, is_plant = pcall(function()
            return decoded and (decoded.plant ~= nil or tostring(decoded.mode):lower() == 'plant')
        end)
        if not (okp and (is_plant or mflag('WOOD') or mflag('STRUCTURAL_PLANT_MAT'))) then return false end
    end
    -- Filter flag on the left, the material flag the item must have on the right.
    for _, pair in ipairs({
        { 'silk', 'SILK' }, { 'yarn', 'YARN' }, { 'leather', 'LEATHER' },
        { 'bone', 'BONE' }, { 'shell', 'SHELL' }, { 'horn', 'HORN' },
        { 'pearl', 'PEARL' }, { 'soap', 'SOAP' }, { 'ivory_tooth', 'TOOTH' },
        { 'hard', 'ITEMS_HARD' }, { 'metal', 'IS_METAL' },
        { 'stone', 'IS_STONE' }, { 'wood', 'WOOD' }, { 'gem', 'IS_GEM' },
    }) do
        if filter_flag(f, pair[1]) and not mflag(pair[2]) then return false end
    end
    if filter_flag(f, 'dyeable') or filter_flag(f, 'dyed') or filter_flag(f, 'sewn_imageless') then
        if not (mflag('THREAD_PLANT') or mflag('SILK') or mflag('YARN')) then return false end
    end
    if filter_flag(f, 'edged') then
        local has_edge = false
        pcall(function()
            local def = dfhack.items.getSubtypeDef(itype, item:getSubtype())
            if def then
                if def.attacks then
                    for i = 0, #def.attacks - 1 do
                        if def.attacks[i].edged then has_edge = true; break end
                    end
                end
                if not has_edge and def.edged then has_edge = true end
            end
        end)
        if not has_edge then return false end
    end
    if filter_flag(f, 'on_ground') and not item.flags.on_ground then return false end
    if filter_flag(f, 'non_artifact') and item.flags.artifact then return false end
    if filter_flag(f, 'crafted_artifact') and not item.flags.artifact then return false end
    -- Turn off the flags already verified, so DFHack's matcher judges only the rest.
    -- ji belongs to the job or reaction template and is scanned against many items,
    -- so every flag changed here must be put back.
    if ji then
        -- Clear the flags we verified above so DFHack's matcher (which has
        -- version quirks for plant/edged) only sees the remaining flags.
        local saved = {}
        local function clear_flag(field, name)
            if f[field] and f[field][name] ~= nil then
                local ok, val = pcall(function() return ji[field][name] end)
                if ok then
                    saved[#saved + 1] = { field, name, val }
                    pcall(function() ji[field][name] = false end)
                end
            end
        end
        for _, p in ipairs({
            { 'flags2', 'plant' }, { 'flags2', 'silk' }, { 'flags2', 'yarn' },
            { 'flags2', 'leather' }, { 'flags2', 'bone' }, { 'flags2', 'shell' },
            { 'flags2', 'horn' }, { 'flags2', 'pearl' }, { 'flags2', 'soap' },
            { 'flags2', 'ivory_tooth' }, { 'flags2', 'dyeable' }, { 'flags2', 'dyed' },
            { 'flags2', 'sewn_imageless' }, { 'flags3', 'hard' }, { 'flags3', 'edged' },
            { 'flags3', 'wood' }, { 'flags3', 'stone' }, { 'flags3', 'metal' },
            { 'flags3', 'gem' }, { 'flags3', 'on_ground' },
            { 'flags3', 'non_artifact' }, { 'flags3', 'crafted_artifact' },
        }) do
            clear_flag(p[1], p[2])
        end
        local okm, mat_ok = true, true
        if mt ~= nil then
            okm, mat_ok = pcall(function() return dfhack.job.isSuitableMaterial(ji, mt, mi, itype) end)
        else
            okm, mat_ok = pcall(function() return dfhack.job.isSuitableMaterial(ji, -1, -1, itype) end)
        end
        -- Restore flags on the template job_item for the next item scan.
        for _, s in ipairs(saved) do pcall(function() ji[s[1]][s[2]] = s[3] end) end
        if okm and mat_ok == false then return false end
    end
    return true
end

local function material_category_matches(item, job_fields)
    if not job_fields or type(job_fields.material_category) ~= 'table' then return true end
    local cat = job_fields.material_category
    local any = false
    for _, v in pairs(cat) do if v == true then any = true; break end end
    if not any then return true end
    local okmt, mt = pcall(function() return item:getActualMaterial() end)
    local okmi, mi = pcall(function() return item:getActualMaterialIndex() end)
    if not okmt or not okmi then return false end
    local okd, d = pcall(dfhack.matinfo.decode, mt, mi)
    if not okd or not d or not d.material then return false end
    local flags = d.material.flags
    local function mf(n)
        local ok, v = pcall(function() return flags[n] == true end)
        return ok and v
    end
    local recognized, matched = false, false
    for k, v in pairs(cat) do
        if v == true then
            if k == 'cloth' then recognized = true; if mf('THREAD_PLANT') then matched = true end
            elseif k == 'silk' then recognized = true; if mf('SILK') then matched = true end
            elseif k == 'yarn' then recognized = true; if mf('YARN') then matched = true end
            elseif k == 'leather' then recognized = true; if mf('LEATHER') then matched = true end
            elseif k == 'wood' or k == 'wood2' then recognized = true; if mf('WOOD') then matched = true end
            elseif k == 'bone' then recognized = true; if mf('BONE') then matched = true end
            elseif k == 'shell' then recognized = true; if mf('SHELL') then matched = true end
            elseif k == 'soap' then recognized = true; if mf('SOAP') then matched = true end
            elseif k == 'tooth' then recognized = true; if mf('TOOTH') then matched = true end
            elseif k == 'horn' then recognized = true; if mf('HORN') then matched = true end
            elseif k == 'pearl' then recognized = true; if mf('PEARL') then matched = true end
            elseif k == 'metal' then recognized = true; if mf('IS_METAL') then matched = true end
            elseif k == 'plant' then
                recognized = true
                if mf('STRUCTURAL_PLANT_MAT') or mf('SEED_MAT') or mf('THREAD_PLANT')
                    or mf('ALCOHOL_PLANT') or mf('POWDER_MISC_PLANT')
                    or mf('LIQUID_MISC_PLANT') or mf('WOOD') then matched = true end
            else
                return true -- unknown category bit: avoid false negatives
            end
        end
    end
    return not recognized or matched
end

local function any_unit(test)
    for _, u in ipairs(df.global.world.units.active) do
        if util.is_fort_animal(u) and test(u) then return true end
    end
    return false
end

-- What a job needs besides items.
local function missing_setup(def)
    local jt = def.job_fields.job_type
    if jt == df.job_type.CollectSand then
        for _, z in ipairs(df.global.world.buildings.other.ZONE_SAND_COLLECTION) do
            if z.spec_sub_flag.active then return nil end
        end
        return 'there is no sand zone: zone.create type=SandCollection on sand (it also needs an empty bag)'
    elseif jt == df.job_type.MilkCreature then
        if not any_unit(function(u) return dfhack.units.isMilkable(u) and dfhack.units.isAdult(u) end) then
            return 'the fort has no adult animal that gives milk'
        end
    end
end

local function preflight_def(def, opts)
    opts = opts or {}
    local exclude_trader = opts.exclude_trader ~= false
    local summaries = def_items_summary(def)
    local filters = {}
    local warnings = {}
    local ready = true
    local trader_excluded = 0
    for idx, f in ipairs(def.items or {}) do
        local ji = make_job_item(f)
        local count, ids = 0, {}
        local all = df.global.world.items.all
        for i = 0, #all - 1 do
            local item = all[i]
            if item then
                if filter_flag(f, 'body_part') or material_category_matches(item, def.job_fields) then
                    if exclude_trader and util.is_trader_item(item) then
                        if item_matches_filter(item, f, ji) then trader_excluded = trader_excluded + 1 end
                    elseif item_matches_filter(item, f, ji) then
                        count = count + 1
                        if #ids < 5 then ids[#ids + 1] = item.id end
                    end
                end
            end
        end
        local req = summaries[idx] or 'unknown requirement'
        filters[#filters + 1] = {
            index = idx,
            required = req,
            quantity = f.quantity or 1,
            matching_items = count,
            sample_ids = ids,
        }
        if count == 0 then
            ready = false
            warnings[#warnings + 1] = 'no available item matches required filter: ' .. req
                .. ' (job may wait or auto-cancel until one is available)'
        end
    end
    local setup = missing_setup(def)
    if setup then
        ready = false
        warnings[#warnings + 1] = setup
    end
    return {
        ready = ready, filters = filters, warnings = warnings,
        exclude_trader = exclude_trader, trader_items_excluded = trader_excluded,
    }
end

-- The material the game's own menu puts on these jobs. DFHack's recipes leave it
-- out, and a job without one is reported as "Make unknown material ...".
local SHOP_MATERIAL = { Carpenters = 'wood', Siege = 'wood', Masons = 'rock', Mechanics = 'rock' }

local function set_menu_material(job, b)
    if b:getType() ~= df.building_type.Workshop then return end
    local kind = SHOP_MATERIAL[df.workshop_type[b:getSubtype()]]
    if not kind or job.mat_type ~= -1 or job.material_category.whole ~= 0 then return end
    local first = job.job_items.elements[0]
    if kind == 'wood' and first.item_type == df.item_type.WOOD then
        job.material_category.wood = true
    elseif kind == 'rock' and first.item_type == df.item_type.BOULDER then
        job.mat_type, job.mat_index = 0, -1
    end
end

-- Queue one task in a workshop or furnace, as picking it from the building's menu
-- does: a job, its type-specific fields, one job item per material it needs, then
-- attached to the building. A workshop holds at most ten. Anything that fails
-- removes the half-made job.
local function add_job_from_def(b, def)
    if #b.jobs >= 10 then return nil, 'workshop queue is full (10 jobs)' end
    local job = dfhack.job.createLinked()
    local ok, err = pcall(function()
        job.job_type = def.job_fields.job_type
        for k, v in pairs(def.job_fields) do
            if k ~= 'job_type' then
                if k == 'material_category' and type(v) == 'table' then
                    for mk, mv in pairs(v) do
                        pcall(function() job.material_category[mk] = mv end)
                    end
                else
                    pcall(function() job[k] = v end)
                end
            end
        end
        -- Reagents that only come inside a container (e.g. lye in a bucket) are not
        -- separate job items.
        local raw_reaction = find_raw_reaction(def.job_fields.reaction_name)
        local contained = contained_reagent_indices(raw_reaction)
        for _, f in ipairs(def.items or {}) do
            local skip = raw_reaction and f.reagent_index and f.reagent_index >= 0
                and contained[f.reagent_index] == true
            if not skip then
                job.job_items.elements:insert('#', make_job_item(f, raw_reaction))
            end
        end
        if #job.job_items.elements > 0 then set_menu_material(job, b) end
    end)
    if not ok then
        pcall(dfhack.job.removeJob, job)
        return nil, 'failed to build job: ' .. tostring(err)
    end
    local assigned = false
    if b:getType() == df.building_type.Workshop then
        assigned = dfhack.job.assignToWorkshop(job, b)
    elseif b:getType() == df.building_type.Furnace then
        if #b.jobs < 10 then
            local okref = pcall(function()
                local ref = df.general_ref_building_holderst:new()
                ref.building_id = b.id
                job.general_refs:insert('#', ref)
                b.jobs:insert('#', job)
            end)
            assigned = okref
        end
    end
    if not assigned then
        pcall(dfhack.job.removeJob, job)
        return nil, 'workshop refused the job (queue full or invalid)'
    end
    local holder = dfhack.job.getHolder(job)
    local out = {
        id = job.id,
        type = tostring(df.job_type[job.job_type]),
        name = (function() local c; pcall(function() c = df.job_type.attrs[job.job_type].caption end); return c and util.utf8(c) or nil end)(),
        label = util.utf8(dfhack.job.getName(job)),   -- as the game words it
        building_id = b.id,
        held = holder ~= nil and holder.id == b.id,
        required_items = def_items_summary(def),
    }
    out.workshop_reachable = workshop_reachable(b)
    return out
end

local STRIP_WORDS = {
    wood = { 'wooden', 'wood' },
    rock = { 'rock', 'stone' },
}

local function synonym_key(name, strip_words)
    local s = name:lower():gsub('_', ' '):gsub('%s+', ' '):gsub('^%s+', ''):gsub('%s+$', '')
    s = s:gsub('^make ', 'construct ')
    if strip_words then
        for _, w in ipairs(strip_words) do
            s = s:gsub(' ' .. w .. ' ', ' ')
        end
    end
    return s
end

local function resolve_def(defs, selector, b)
    -- selector may be numeric index or a case-insensitive name/job type.
    local num = tonumber(selector)
    if num and defs[num] then return defs[num], num end
    local want = tostring(selector):lower():gsub('_', ' ')
    local by_type = nil
    for idx, def in pairs(defs) do
        if def.name and def.name:lower() == want then return def, idx end
        local jt = def_job_type_name(def)
        if selector == jt then by_type = by_type or { def, idx } end
    end
    if by_type then return by_type[1], by_type[2] end
    -- Forgiving fallback for single-material shops: treat make/construct alike
    -- and drop redundant material words ("make wooden barrel" -> "make barrel",
    -- "construct rock statue" -> "construct statue"). Only accept a unique match.
    local kind = b and b:getType() == df.building_type.Workshop
        and SHOP_MATERIAL[df.workshop_type[b:getSubtype()]]
    local strip = kind and STRIP_WORDS[kind]
    if strip then
        local want_key = synonym_key(want, strip)
        local match, match_idx, count = nil, nil, 0
        for idx, def in pairs(defs) do
            if def.name and synonym_key(def.name, strip) == want_key then
                match, match_idx, count = def, idx, count + 1
            end
        end
        if count == 1 then return match, match_idx end
    end
    return nil, nil
end

M["workshop.list_jobs"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local id, e = util.integer(args.building_id, 'building_id', { min = 0 })
    if not id then return nil, e end
    local b, berr = find_workshop(id)
    if not b then return nil, berr end
    local defs, derr = job_defs_for(b)
    if not defs then return nil, derr end
    local filter = args.filter and tostring(args.filter):lower() or nil
    local out = {}
    for idx, def in pairs(defs) do
        local name = def.name and util.utf8(def.name) or nil
        local jt = def_job_type_name(def)
        local keep = true
        if filter then
            local hit = (name and name:lower():find(filter, 1, true))
                or (jt and jt:lower():find(filter, 1, true))
                or (args.filter and tostring(args.filter) == tostring(jt))
            if not hit then keep = false end
        end
        if keep then
            out[#out + 1] = {
                id = idx,
                name = name,
                job_type = jt,
                job_type_id = def.job_fields and def.job_fields.job_type or nil,
                material_category = def.job_fields and def.job_fields.mat_type or nil,
                items = def_items_summary(def),
            }
        end
    end
    table.sort(out, function(a, b) return (a.name or '') < (b.name or '') end)
    return {
        building_id = id,
        building_type = tostring(df.building_type[b:getType()]),
        workshop_type = b:getType() == df.building_type.Workshop and tostring(df.workshop_type[b:getSubtype()]) or tostring(df.furnace_type[b:getSubtype()]),
        count = #out,
        jobs = out,
        note = (is_forge(b) and next(defs) == nil) and NO_METAL or nil,
    }
end

M["workshop.add_job"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local id, e = util.integer(args.building_id, 'building_id', { min = 0 })
    if not id then return nil, e end
    local b, berr = find_workshop(id)
    if not b then return nil, berr end
    local selector = args.job or args.name
    if selector == nil then return nil, 'job name, job type, or index is required (see workshop.list_jobs)' end
    local count, ce = util.integer(args.count or 1, 'count', { min = 1, max = 10 })
    if not count then return nil, ce end
    local raw_exclude = args.exclude_trader
    if raw_exclude == nil then raw_exclude = args.owned_only end
    local exclude_trader = util.bool(raw_exclude, true)
    if exclude_trader == nil then return nil, 'exclude_trader/owned_only must be boolean' end
    local defs, derr = job_defs_for(b)
    if not defs then return nil, derr end
    local def, key = resolve_def(defs, selector, b)
    if not def and is_forge(b) then   -- hundreds of names: point at the list instead
        if next(defs) == nil then return nil, NO_METAL end
        return nil, ('unknown job %q for this forge; search with workshop.list_jobs building_id=%d filter=WORD'):format(tostring(selector), id)
    end
    if not def then
        return nil, unknown_job(selector, b, defs)
    end
    -- A queue holds 10. Add what fits and say how many did not.
    local room = 10 - #b.jobs
    if room <= 0 then return nil, 'workshop queue is full (10/10); nothing added' end
    local not_added = count > room and count - room or nil
    count = math.min(count, room)
    local preflight = preflight_def(def, { exclude_trader = exclude_trader })
    preflight.workshop_reachable = workshop_reachable(b)
    for _, w in ipairs(preflight.warnings) do ctx.warn(w) end
    local created = {}
    for _ = 1, count do
        local job, jerr = add_job_from_def(b, def)
        if not job then
            -- Roll back any jobs from this call to keep the operation atomic.
            for _, made in ipairs(created) do
                local node = df.global.world.jobs.list.next
                while node do
                    local nxt = node.next
                    if node.item and node.item.id == made.id then
                        pcall(dfhack.job.removeJob, node.item)
                        break
                    end
                    node = nxt
                end
            end
            return nil, jerr
        end
        created[#created + 1] = job
    end
    local bx, by, bz
    pcall(function() bx, by, bz = b.centerx, b.centery, b.z end)
    if not bx then pcall(function() bx, by, bz = b.x1, b.y1, b.z end) end
    return {
        building_id = id,
        job_name = def.name and util.utf8(def.name) or nil,
        job_type = def_job_type_name(def),
        key = key,
        added = #created,
        not_added = not_added,
        queue = #b.jobs .. '/10',
        jobs = created,
        preflight = preflight,
        revealed = (bx and bz) and util.auto_reveal(args, { x = bx, y = by, z = bz }) or nil,
    }
end

M._item_matches_filter = item_matches_filter

M["workshop.preflight"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local id, e = util.integer(args.building_id, 'building_id', { min = 0 })
    if not id then return nil, e end
    local b, berr = find_workshop(id)
    if not b then return nil, berr end
    local selector = args.job or args.name
    if selector == nil then return nil, 'job name, job type, or index is required (see workshop.list_jobs)' end
    local raw_exclude = args.exclude_trader
    if raw_exclude == nil then raw_exclude = args.owned_only end
    local exclude_trader = util.bool(raw_exclude, true)
    if exclude_trader == nil then return nil, 'exclude_trader/owned_only must be boolean' end
    local defs, derr = job_defs_for(b)
    if not defs then return nil, derr end
    local def, key = resolve_def(defs, selector, b)
    if not def then
        return nil, unknown_job(selector, b, defs)
    end
    local preflight = preflight_def(def, { exclude_trader = exclude_trader })
    preflight.building_id = id
    preflight.key = key
    preflight.job_name = def.name and util.utf8(def.name) or nil
    preflight.job_type = def_job_type_name(def)
    preflight.workshop_reachable = workshop_reachable(b)
    return preflight
end

M._meta = {
    ["workshop.list_jobs"] = { read = true, description = "List jobs available at a workshop/furnace with their required item filters; optional filter substring matches job name/type", params = { "building_id", "filter" } },
    ["workshop.add_job"] = { read = false, description = "Queue a job at a specific workshop/furnace using DFHack's native recipe filters; returns a material preflight and warns when no candidate items exist; exclude_trader defaults true; adds as many of count as the 10-job queue holds (queue, not_added)", params = { "building_id", "job", "count", "exclude_trader", "name", "owned_only" } },
    ["workshop.preflight"] = { read = true, description = "Check whether a workshop job's required item filters have matching available items before queueing; trader-flagged items are excluded by default (exclude_trader=false to include)", params = { "building_id", "job", "exclude_trader", "name", "owned_only" } },
}

return M
