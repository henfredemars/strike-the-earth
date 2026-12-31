-- Marking tiles for work: digging, smoothing, engraving, felling and gathering.
-- These only set marks; the game turns marks into jobs as workers get to them.
local util = require('dfctl.util')
local utils = require('utils')
local M = {}

local MODES = {
    mine = 'dig', channel = 'dig', upstair = 'dig', downstair = 'dig',
    updownstair = 'dig', ramp = 'dig', gather = 'dig',
    chop = 'chop', smooth = 'smooth', engrave = 'engrave', fortification = 'smooth',
    clear = 'clear', remove_construction = 'remove',
}

local DIG_ENUM = {
    mine = df.tile_dig_designation.Default,
    channel = df.tile_dig_designation.Channel,
    upstair = df.tile_dig_designation.UpStair,
    downstair = df.tile_dig_designation.DownStair,
    updownstair = df.tile_dig_designation.UpDownStair,
    ramp = df.tile_dig_designation.Ramp,
}

local function parse_bounds(args)
    local p1, e = util.pos({ x = args.x1, y = args.y1, z = args.z1 })
    if not p1 then return nil, 'x1/y1/z1: ' .. e end
    local p2, e2 = util.pos({ x = args.x2, y = args.y2, z = args.z2 })
    if not p2 then return nil, 'x2/y2/z2: ' .. e2 end
    if p2.x < p1.x then p1.x, p2.x = p2.x, p1.x end
    if p2.y < p1.y then p1.y, p2.y = p2.y, p1.y end
    if p2.z < p1.z then p1.z, p2.z = p2.z, p1.z end
    return p1, p2
end

local function mark_block_designated(pos)
    pcall(function() dfhack.maps.getTileBlock(pos).flags.designated = true end)
end

-- The jobs a dig mark turns into; on a construction it is a removal.
local function is_mark_job(j)
    return j.job_type == df.job_type.Dig or j.job_type == df.job_type.RemoveConstruction
end

local function cancel_dig_jobs_at(pos)
    local canceled = 0
    local doomed = {}
    -- world.jobs.list is not always a plain next-linked list; utils.listpairs
    -- handles the actual container shape used by this DFHack build.
    for _, j in utils.listpairs(df.global.world.jobs.list) do
        if j and is_mark_job(j) and j.pos
            and j.pos.x == pos.x and j.pos.y == pos.y and j.pos.z == pos.z
        then
            doomed[#doomed + 1] = j
        end
    end
    for _, j in ipairs(doomed) do
        pcall(dfhack.job.removeJob, j)
    end
    -- Verify removal from the live job list; a pcall can succeed even if the
    -- game refuses to cancel a claimed job.
    local remaining = 0
    for _, j in utils.listpairs(df.global.world.jobs.list) do
        if j and is_mark_job(j) and j.pos
            and j.pos.x == pos.x and j.pos.y == pos.y and j.pos.z == pos.z
        then
            pcall(dfhack.job.removeJob, j)
        end
    end
    for _, j in utils.listpairs(df.global.world.jobs.list) do
        if j and is_mark_job(j) and j.pos
            and j.pos.x == pos.x and j.pos.y == pos.y and j.pos.z == pos.z
        then
            remaining = remaining + 1
        end
    end
    canceled = #doomed - math.min(#doomed, remaining)
    return canceled, remaining
end

local function get_priority_event(block, create)
    local events = block.block_events
    for i = 0, #events - 1 do
        local ev = events[i]
        if ev and ev:getType() == df.block_square_event_type.designation_priority then
            return ev
        end
    end
    if create then
        events:insert('#', { new = df.block_square_event_designation_priorityst })
        return events[#events - 1]
    end
    return nil
end

local function set_designation_priority(pos, priority)
    pcall(function()
        local block = dfhack.maps.getTileBlock(pos)
        if not block then return end
        local ev = get_priority_event(block, priority > 0)
        if ev then ev.priority[pos.x % 16][pos.y % 16] = priority * 1000 end
    end)
end

local function dig_preflight()
    local miners = 0
    local okc, citizens = pcall(dfhack.units.getCitizens)
    if okc and citizens then
        for _, u in ipairs(citizens) do
            if u and dfhack.units.isAlive(u) and u.status.labors[df.unit_labor.MINE] == true then
                miners = miners + 1
            end
        end
    end
    local picks = 0
    local all = df.global.world.items.all
    for i = 0, #all - 1 do
        local it = all[i]
        if it and not it.flags.forbid then
            local desc = ''
            pcall(function() desc = dfhack.items.getReadableDescription(it) or '' end)
            if desc:lower():find('pick', 1, true) then picks = picks + 1 end
        end
    end
    return { miners_with_mine_labor = miners, pickaxes = picks }
end

local DIG_MODES = {
    mine = true, channel = true, upstair = true, downstair = true, updownstair = true, ramp = true,
}

local function is_tree_trunk(pos, tt)
    tt = tt or dfhack.maps.getTileType(pos)
    local name = tostring(df.tiletype[tt] or '')
    if name:find('TreeTrunk', 1, true) then return true end
    return false
end

-- Smoothing or engraving a plot strips the soil or mud that the crops grow in.
local function is_farm_plot(pos)
    local building = dfhack.buildings.findAtTile(pos)
    return building ~= nil and building:getType() == df.building_type.FarmPlot
end

-- Smoothed floor can't be planted, so smoothing beside a plot can block its growth.
local FARM_MARGIN = 3

-- Floor tiles in the box that smoothing would change within FARM_MARGIN of a plot.
local function floors_near_farms(p1, p2)
    local plots = df.global.world.buildings.other.FARM_PLOT
    local function near(x, y, z)
        for _, b in ipairs(plots) do
            if b.z == z and x >= b.x1 - FARM_MARGIN and x <= b.x2 + FARM_MARGIN
                and y >= b.y1 - FARM_MARGIN and y <= b.y2 + FARM_MARGIN then return true end
        end
        return false
    end
    local n = 0
    for z = p1.z, p2.z do
        for x = p1.x, p2.x do
            for y = p1.y, p2.y do
                local pos = { x = x, y = y, z = z }
                local flags = near(x, y, z) and dfhack.maps.getTileFlags(pos)
                if flags and not flags.hidden and flags.smooth == 0 and not is_farm_plot(pos) then
                    local attrs = df.tiletype.attrs[dfhack.maps.getTileType(pos)]
                    if attrs.shape == df.tiletype_shape.FLOOR and attrs.special ~= df.tiletype_special.SMOOTH then
                        n = n + 1
                    end
                end
            end
        end
    end
    return n
end

-- Mark one tile, or say why it cannot be. flags.dig holds the dig kind (also used
-- to gather shrubs); flags.smooth is 1 to smooth (or carve a fortification into an
-- already smooth wall) and 2 to engrave.
-- The game's "remove construction": marks a built one for a dwarf to take down,
-- and cancels one not yet built at once.
local function remove_construction(pos, flags, dry)
    local b = dfhack.buildings.findAtTile(pos)
    local planned = b and b:getType() == df.building_type.Construction
    if planned and b:getBuildStage() >= b:getMaxBuildStage() then
        -- until the next tick the game still holds the finished building, and
        -- designateRemove says yes without marking anything
        return false, 'finished this instant: let a little time pass'
    end
    if not planned then
        if flags.hidden or not dfhack.constructions.findAtTile(pos) then return false, 'no construction' end
        if flags.dig == df.tile_dig_designation.Default then return false, 'already designated' end
    end
    if dry then return true end
    if not dfhack.constructions.designateRemove(pos) then return false, 'no construction' end
    if not planned and dfhack.maps.getTileFlags(pos).dig ~= df.tile_dig_designation.Default then
        return false, 'the game did not take the mark'
    end
    return true
end

-- Tiles of liquid the player can see beside or above the constructions in a box.
local function liquid_beside_constructions(p1, p2)
    local wet, n = {}, 0
    for z = p1.z, p2.z do
        for x = p1.x, p2.x do
            for y = p1.y, p2.y do
                if dfhack.constructions.findAtTile(x, y, z) then
                    for _, d in ipairs({ { 0, 0, 0 }, { 1, 0, 0 }, { -1, 0, 0 }, { 0, 1, 0 }, { 0, -1, 0 }, { 0, 0, 1 } }) do
                        local nx, ny, nz = x + d[1], y + d[2], z + d[3]
                        local key = nx .. ',' .. ny .. ',' .. nz
                        local f = not wet[key] and dfhack.maps.isValidTilePos(nx, ny, nz)
                            and dfhack.maps.getTileFlags(nx, ny, nz)
                        if f and not f.hidden and util.risky_liquid(f) then
                            wet[key] = true
                            n = n + 1
                        end
                    end
                end
            end
        end
    end
    return n
end

local function apply_mode(pos, flags, mode, start_pos, check_reach, dry)
    if check_reach and mode ~= 'clear' then
        local reachable, why = util.reachable_from_fort(pos, start_pos)
        if not reachable then return false, why or 'unreachable' end
    end
    local tt = dfhack.maps.getTileType(pos)
    local attrs = df.tiletype.attrs[tt]
    local shape = attrs and attrs.shape or -1
    if mode == 'chop' then
        if flags.hidden then return false, 'hidden' end
        if not is_tree_trunk(pos, tt) then return false, 'not a tree trunk' end
        local plant = dfhack.maps.getPlantAtTile(pos)
        if not plant then return false, 'no plant' end
        if dfhack.designations.isMarkedPlant and dfhack.designations.isMarkedPlant(plant) then
            return false, 'already marked'
        end
        dfhack.designations.markPlant(plant)
        return true
    end
    if mode == 'gather' then
        if flags.hidden or shape ~= df.tiletype_shape.SHRUB then return false, 'not a gatherable shrub' end
        if flags.dig == df.tile_dig_designation.Default then return false, 'already designated' end
        flags.dig = df.tile_dig_designation.Default
        return true
    end
    if mode == 'smooth' then
        if flags.hidden then return false, 'hidden' end
        if is_farm_plot(pos) then return false, 'farm plot' end
        if shape ~= df.tiletype_shape.WALL and shape ~= df.tiletype_shape.FLOOR then
            return false, 'not a wall or floor'
        end
        if flags.smooth == 1 or flags.smooth == 2 then return false, 'already smooth/engraved' end
        flags.smooth = 1
        return true
    end
    if mode == 'fortification' then
        -- the game carves slits by "smoothing" a wall that is already smooth
        if flags.hidden then return false, 'hidden' end
        if shape ~= df.tiletype_shape.WALL or attrs.special ~= df.tiletype_special.SMOOTH then
            return false, 'not a smoothed wall (designate mode=smooth first)'
        end
        if flags.smooth == 1 then return false, 'already designated' end
        flags.smooth = 1
        return true
    end
    if mode == 'engrave' then
        if flags.hidden then return false, 'hidden' end
        if is_farm_plot(pos) then return false, 'farm plot' end
        if shape ~= df.tiletype_shape.WALL and shape ~= df.tiletype_shape.FLOOR then
            return false, 'not a wall or floor'
        end
        if flags.smooth == 2 then return false, 'already engraving designation' end
        if flags.smooth ~= 1 and (attrs.special ~= df.tiletype_special.SMOOTH) then
            return false, 'tile is not smoothed'
        end
        flags.smooth = 2
        return true
    end
    if mode == 'remove_construction' then return remove_construction(pos, flags, dry) end
    if mode == 'clear' then
        local changed = false
        if flags.dig ~= df.tile_dig_designation.No then flags.dig = df.tile_dig_designation.No; changed = true end
        if flags.smooth and flags.smooth ~= 0 then flags.smooth = 0; changed = true end
        local plant = dfhack.maps.getPlantAtTile(pos)
        if plant and dfhack.designations.isMarkedPlant and dfhack.designations.isMarkedPlant(plant) then
            dfhack.designations.unmarkPlant(plant)
            changed = true
        end
        return changed, changed and nil or 'no designation'
    end
    local target = DIG_ENUM[mode]
    if not target then return false, 'unsupported mode' end
    if mode == 'mine' and flags.hidden then
        -- mining hidden rock is a normal player designation
    end
    if mode == 'mine' and shape ~= df.tiletype_shape.WALL then
        return false, 'not a solid wall'
    end
    if mode ~= 'mine' and mode ~= 'gather' then
        if shape == df.tiletype_shape.STAIR_UP or shape == df.tiletype_shape.STAIR_DOWN
            or shape == df.tiletype_shape.STAIR_UPDOWN then
            return false, 'already a staircase'
        end
    end
    if flags.dig == target then return false, 'already designated' end
    flags.dig = target
    return true
end

-- Aquifer tiles that would leak into a dig: in or beside the rectangle, or right
-- above it. Hidden tiles count: draining aquifers is allowed (AGENTS.md).
local function aquifer_near(p1, p2)
    local n = 0
    for z = p1.z, p2.z + 1 do
        local pad = z <= p2.z and 1 or 0
        for x = p1.x - pad, p2.x + pad do
            for y = p1.y - pad, p2.y + pad do
                local pos = { x = x, y = y, z = z }
                if dfhack.maps.getTileFlags(pos) and dfhack.maps.isTileAquifer(pos) then n = n + 1 end
            end
        end
    end
    return n
end

-- The body of designate.rect: validate the box, warn about what would make digging
-- fail (water, no miner, no pick), check someone can get there, then mark tile by
-- tile. A designation is only a mark on the tile (flags.dig / flags.smooth); the
-- game creates the jobs from the marks afterwards, so a mark nobody can reach just
-- sits there silently.
local function do_rect(args, ctx, override_mode)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local mode = override_mode or tostring(args.mode or '')
    if not MODES[mode] then
        local names = util.sorted_keys(MODES)
        return nil, 'unknown mode; choices: ' .. table.concat(names, ', ')
    end
    local p1, p2 = parse_bounds(args)
    if not p1 then return nil, p2 end
    local sx, sy, sz = dfhack.maps.getTileSize()
    if p1.x < 0 or p1.y < 0 or p1.z < 0 or p2.x >= sx or p2.y >= sy or p2.z >= sz then
        return nil, ('rectangle outside map (%dx%dx%d)'):format(sx, sy, sz)
    end
    local total = (p2.x - p1.x + 1) * (p2.y - p1.y + 1) * (p2.z - p1.z + 1)
    if total > 5000 then return nil, ('rectangle too large (%d tiles; limit 5000)'):format(total) end
    local dry, de = util.bool_arg(args.dry_run, 'dry_run', false)
    if dry == nil then return nil, de end
    local check_reach_raw, cre = util.bool_arg(args.check_reachability, 'check_reachability', true)
    if check_reach_raw == nil then return nil, cre end
    local check_reach = check_reach_raw and mode ~= 'clear'
    local priority = nil
    if mode ~= 'clear' then
        priority, errf = util.integer(args.priority ~= nil and args.priority or 3, 'priority', { min = 1, max = 7 })
        if not priority then return nil, errf end
    end
    local confirm, ce = util.bool_arg(args.confirm, 'confirm', false)
    if confirm == nil then return nil, ce end
    if mode == 'smooth' and not confirm then
        local near = floors_near_farms(p1, p2)
        if near > 0 then
            local msg = ('%d floor tile(s) are within %d tiles of a farm plot; smoothing them can block '
                .. 'farm expansion. If you are sure, repeat with confirm=true'):format(near, FARM_MARGIN)
            if not dry then return nil, msg .. ' (nothing was designated)' end
            ctx.warn(msg)
        end
    end
    -- A dig or removal close to liquid marks nothing unless confirm=true says to.
    local risks = {}
    if mode == 'remove_construction' then
        local wet = liquid_beside_constructions(p1, p2)
        if wet > 0 then
            risks[1] = ('WATER OR MAGMA: %d tile(s) of liquid are beside or above these constructions; '
                .. 'removing a wall or floor that holds it back lets it through'):format(wet)
        end
    elseif DIG_MODES[mode] then
        risks = util.fluid_warnings(p1, p2)
    end
    if #risks > 0 and not confirm and not dry then
        return nil, ('%s: %s. NOTHING was designated. If you have looked and still want it, repeat with confirm=true')
            :format(util.FLUID_REFUSED, table.concat(risks, '; '))
    end
    for _, risk in ipairs(risks) do ctx.warn(risk) end
    local preflight = nil
    if DIG_MODES[mode] then
        local wet = aquifer_near(p1, p2)
        if wet > 0 then
            ctx.warn(('AQUIFER: %d water-bearing tiles in, beside or above this dig; it will flood. '
                .. 'Drain first: world.aquifer action=drain all=true'):format(wet))
        end
        preflight = dig_preflight()
        if preflight.miners_with_mine_labor == 0 then
            ctx.warn('no citizens have MINE labor enabled; dig designations will not be worked until a miner is enabled')
        end
        if preflight.pickaxes == 0 then
            ctx.warn('no available pickaxes found; miners cannot dig until one is available')
        end
    end
    -- Reachability: trees and shrubs are separate targets, so each is checked; a dug or
    -- smoothed area only needs one reachable tile, since miners work inward from it.
    local start_pos = nil -- let util try all citizen positions
    -- Plant/gather targets are independent and checked per tile. Dig/smooth
    -- rectangles are validated as an area so an interior wall tile of a
    -- multi-tile mine/channel designation is not wrongly skipped.
    local per_tile_reach = check_reach and (mode == 'chop' or mode == 'gather')
    local area_reachable = nil
    if check_reach and not per_tile_reach then
        area_reachable = false
        for z = p1.z, p2.z do
            if area_reachable then break end
            for x = p1.x, p2.x do
                if area_reachable then break end
                for y = p1.y, p2.y do
                    if util.reachable_from_fort({ x = x, y = y, z = z }, start_pos) then
                        area_reachable = true
                        break
                    end
                end
            end
        end
        if not area_reachable and (mode == 'upstair' or mode == 'downstair' or mode == 'updownstair') then
            -- Staircases carved from a landing directly above/below: the miner
            -- can stand on the existing stair/floor on the adjacent z-level and
            -- carve the connecting stair tile.
            for x = p1.x, p2.x do
                if area_reachable then break end
                for y = p1.y, p2.y do
                    if util.reachable_from_fort({ x = x, y = y, z = p2.z + 1 })   -- above the top
                        or util.reachable_from_fort({ x = x, y = y, z = p1.z - 1 }) then
                        area_reachable = true
                        break
                    end
                end
            end
        end
        if not area_reachable then
            return {
                mode = mode, dry_run = dry,
                bounds = { x1 = p1.x, y1 = p1.y, z1 = p1.z, x2 = p2.x, y2 = p2.y, z2 = p2.z },
                scanned = total, changed = 0, skipped = total,
                skip_reasons = { unreachable = total },
                reachability_checked = true, area_reachable = false,
                samples = {},
            }
        end
    end
    -- Every tile is judged by apply_mode, which either sets the mark or says why not;
    -- the reasons are counted so the reply can explain a smaller result than asked.
    local changed, skipped, reasons = 0, 0, {}
    local canceled_jobs = 0
    local leftover_dig_jobs = 0
    local samples = {}
    local limit, sle = util.integer(args.sample_limit or 20, 'sample_limit', { min = 0, max = 5000 })
    if not limit then return nil, sle end
    for z = p1.z, p2.z do
        for x = p1.x, p2.x do
            for y = p1.y, p2.y do
                local pos = { x = x, y = y, z = z }
                local flags = dfhack.maps.getTileFlags(pos)
                if not flags then
                    skipped = skipped + 1
                else
                    -- A dry run makes the mark to learn whether it would take, then puts it back.
                    if dry then
                        local before_dig, before_smooth = flags.dig, flags.smooth
                        local ok, reason = apply_mode(pos, flags, mode, start_pos, per_tile_reach, true)
                        if ok then
                            changed = changed + 1
                            if #samples < limit then samples[#samples + 1] = { x = x, y = y, z = z } end
                        else
                            skipped = skipped + 1
                            if reason then reasons[reason] = (reasons[reason] or 0) + 1 end
                        end
                        flags.dig, flags.smooth = before_dig, before_smooth
                        -- dry-run cannot reliably undo plant marks; undo by toggling is unsafe, so
                        -- chop dry-run only reports eligibility without marking.
                    else
                        -- Once a miner has taken a job the tile's mark is gone, so clearing has to cancel
                        -- jobs as well as marks.
                        if mode == 'clear' then
                            -- Cancel matching jobs even if the tile's designation
                            -- flag is already cleared (orphan/claimed jobs).
                            local cj, rem = cancel_dig_jobs_at(pos)
                            canceled_jobs = canceled_jobs + cj
                            leftover_dig_jobs = leftover_dig_jobs + (rem or 0)
                        end
                        local ok, reason = apply_mode(pos, flags, mode, start_pos, per_tile_reach)
                        if ok then
                            changed = changed + 1
                            -- The game only scans map blocks flagged as holding new designations.
                            if mode ~= 'clear' then
                                mark_block_designated(pos)
                                if priority then set_designation_priority(pos, priority) end
                            end
                            if #samples < limit then samples[#samples + 1] = { x = x, y = y, z = z } end
                        else
                            skipped = skipped + 1
                            if reason then reasons[reason] = (reasons[reason] or 0) + 1 end
                        end
                    end
                end
            end
        end
    end
    local revealed = nil
    if not dry and changed > 0 then
        revealed = util.auto_reveal(args, {
            x = math.floor((p1.x + p2.x) / 2),
            y = math.floor((p1.y + p2.y) / 2),
            z = p1.z,
        })
    end
    if leftover_dig_jobs > 0 then
        ctx.warn(('clear could not cancel %d Dig job(s); cancel them individually with jobs.cancel'):format(leftover_dig_jobs))
    end
    return {
        mode = mode,
        dry_run = dry,
        bounds = { x1 = p1.x, y1 = p1.y, z1 = p1.z, x2 = p2.x, y2 = p2.y, z2 = p2.z },
        scanned = total,
        changed = changed,
        skipped = skipped,
        canceled_jobs = canceled_jobs,
        leftover_dig_jobs = leftover_dig_jobs,
        skip_reasons = reasons,
        reachability_checked = check_reach,
        area_reachable = area_reachable,
        priority = priority,
        preflight = preflight,
        revealed = revealed,
        samples = samples,
    }
end

-- Chop dry-run needs special handling so it never marks plants.
local _do_rect = do_rect
do_rect = function(args, ctx, override_mode)
    local mode = override_mode or tostring(args.mode or '')
    local dry, de = util.bool_arg(args.dry_run, 'dry_run', false)
    if dry == nil then return nil, de end
    if mode == 'chop' and dry then
        -- Apply the full preview with a guarded markPlant/unmarkPlant pair.
        local orig_mark = dfhack.designations.markPlant
        dfhack.designations.markPlant = function() end
        local ok, res, err = pcall(_do_rect, args, ctx, override_mode)
        dfhack.designations.markPlant = orig_mark
        if not ok then return nil, res end
        return res, err
    end
    return _do_rect(args, ctx, override_mode)
end

-- Accepts corners (x1..z2) or a one-level room (x, y, z, width, height).
M["designate.rect"] = function(args, ctx)
    if args.width == nil and args.height == nil then return do_rect(args, ctx) end
    if args.x1 or args.y1 or args.z1 or args.x2 or args.y2 or args.z2 then
        return nil, 'give either x,y,z,width,height or x1..z2, not both'
    end
    local x, e = util.integer(args.x, 'x', { min = 0 }); if not x then return nil, e end
    local y; y, e = util.integer(args.y, 'y', { min = 0 }); if not y then return nil, e end
    local z; z, e = util.integer(args.z, 'z', { min = 0 }); if not z then return nil, e end
    local width; width, e = util.integer(args.width, 'width', { min = 1, max = 60 }); if not width then return nil, e end
    local height; height, e = util.integer(args.height, 'height', { min = 1, max = 60 }); if not height then return nil, e end
    local req = {}
    for k, v in pairs(args) do req[k] = v end
    req.mode = args.mode or 'mine'
    req.x1, req.y1, req.z1 = x, y, z
    req.x2, req.y2, req.z2 = x + width - 1, y + height - 1, z
    return do_rect(req, ctx)
end

-- Where to look for trees and shrubs: where the fort started, but up at the
-- surface if the dwarves there are now underground.
local function surface_ref()
    local ref = util.fort_start_pos()
    if not ref then return nil end
    local _, _, sz = dfhack.maps.getTileSize()
    for z = ref.z, sz - 1 do
        local flags = dfhack.maps.getTileFlags({ x = ref.x, y = ref.y, z = z })
        if flags and flags.outside then return { x = ref.x, y = ref.y, z = z } end
    end
    return ref
end

M["designate.gather"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local count, ce = util.integer(args.count or 1, 'count', { min = 1, max = 200 })
    if not count then return nil, ce end
    local dry, de = util.bool_arg(args.dry_run, 'dry_run', false)
    if dry == nil then return nil, de end
    local check_reach, cre = util.bool_arg(args.check_reachability, 'check_reachability', true)
    if check_reach == nil then return nil, cre end
    local sx, sy, sz = dfhack.maps.getTileSize()
    local ref
    if args.x ~= nil or args.y ~= nil or args.z ~= nil then
        local p, pe = util.pos(args)
        if not p then return nil, pe end
        ref = p
    else
        ref = surface_ref()
        if not ref then return nil, 'no citizen position to use as reference; pass x,y,z' end
    end
    local radius, re = util.integer(args.radius ~= nil and args.radius or 100, 'radius', { min = 0, max = 500 })
    if not radius then return nil, re end
    local x1, x2, y1, y2 = 0, sx - 1, 0, sy - 1
    if radius > 0 then
        x1 = util.clamp(ref.x - radius, 0, sx - 1)
        x2 = util.clamp(ref.x + radius, 0, sx - 1)
        y1 = util.clamp(ref.y - radius, 0, sy - 1)
        y2 = util.clamp(ref.y + radius, 0, sy - 1)
    end
    -- without a z, every level: the game's list of plants says where the shrubs are
    local only_z = args.z ~= nil and util.clamp(ref.z, 0, sz - 1) or nil
    local candidates = {}
    local scanned, already, unreachable = 0, 0, 0
    for _, plant in ipairs(df.global.world.plants.all) do
        local x, y, z = plant.pos.x, plant.pos.y, plant.pos.z
        if x >= x1 and x <= x2 and y >= y1 and y <= y2 and (not only_z or z == only_z) then
            local pos = { x = x, y = y, z = z }
            local tt = dfhack.maps.getTileType(pos)
            if tt and df.tiletype.attrs[tt].shape == df.tiletype_shape.SHRUB then
                scanned = scanned + 1
                local flags = dfhack.maps.getTileFlags(pos)
                if not flags.hidden then
                    if flags.dig == df.tile_dig_designation.Default then
                        already = already + 1
                    elseif check_reach and not util.reachable_from_fort(pos) then
                        unreachable = unreachable + 1
                    else
                        local dx, dy, dz = x - ref.x, y - ref.y, z - ref.z
                        candidates[#candidates + 1] = { pos = pos, flags = flags, dist = dx * dx + dy * dy + 100 * dz * dz }
                    end
                end
            end
        end
    end
    table.sort(candidates, function(a, b)
        if a.dist ~= b.dist then return a.dist < b.dist end
        if a.pos.y ~= b.pos.y then return a.pos.y < b.pos.y end
        return a.pos.x < b.pos.x
    end)
    local chosen = {}
    for i = 1, math.min(count, #candidates) do
        local c = candidates[i]
        if dry then
            chosen[#chosen + 1] = { x = c.pos.x, y = c.pos.y, z = c.pos.z }
        else
            c.flags.dig = df.tile_dig_designation.Default
            mark_block_designated(c.pos)
            chosen[#chosen + 1] = { x = c.pos.x, y = c.pos.y, z = c.pos.z }
        end
    end
    local remaining = math.max(0, #candidates - #chosen)
    if #chosen < count then
        if scanned == 0 then
            ctx.warn(('no gatherable shrubs found (radius %d around %d,%d, %s)'):format(radius, ref.x, ref.y,
                only_z and ('level ' .. only_z) or 'all levels'))
        else
            ctx.warn(('only found %d of %d requested reachable unmarked shrubs (already designated %d, unreachable %d)'):format(#chosen, count, already, unreachable))
        end
    end
    local revealed = nil
    if not dry and #chosen > 0 then
        revealed = util.auto_reveal(args, chosen[1])
    end
    return {
        requested = count,
        designated = #chosen,
        dry_run = dry,
        reference = { x = ref.x, y = ref.y, z = z },
        radius = radius,
        shrubs_scanned = scanned,
        already_designated = already,
        unreachable = unreachable,
        remaining_unmarked_reachable = remaining,
        reachability_checked = check_reach,
        revealed = revealed,
        plants = chosen,
    }
end

-- Mark the N reachable trees nearest a point for felling. A tree is many tiles; its
-- trunk tiles are what count, and marking goes through dfhack.designations, which
-- handles the tree as one plant. Only one level is scanned: the reference's, by
-- default the surface.
M["designate.trees"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local count, ce = util.integer(args.count or 1, 'count', { min = 1, max = 200 })
    if not count then return nil, ce end
    local dry, de = util.bool_arg(args.dry_run, 'dry_run', false)
    if dry == nil then return nil, de end
    local check_reach, cre = util.bool_arg(args.check_reachability, 'check_reachability', true)
    if check_reach == nil then return nil, cre end
    local warn_remaining, we2 = util.integer(args.warn_remaining ~= nil and args.warn_remaining or 5, 'warn_remaining', { min = 0, max = 100000 })
    if not warn_remaining then return nil, we2 end
    local sx, sy, sz = dfhack.maps.getTileSize()
    local ref
    if args.x ~= nil or args.y ~= nil or args.z ~= nil then
        local p, pe = util.pos(args)
        if not p then return nil, pe end
        ref = p
    else
        ref = surface_ref()
        if not ref then return nil, 'no citizen position to use as reference; pass x,y,z' end
    end
    local radius, re = util.integer(args.radius ~= nil and args.radius or 100, 'radius', { min = 0, max = 500 })
    if not radius then return nil, re end
    local x1, x2 = 0, sx - 1
    local y1, y2 = 0, sy - 1
    if radius > 0 then
        x1 = util.clamp(ref.x - radius, 0, sx - 1)
        x2 = util.clamp(ref.x + radius, 0, sx - 1)
        y1 = util.clamp(ref.y - radius, 0, sy - 1)
        y2 = util.clamp(ref.y + radius, 0, sy - 1)
    end
    local z = util.clamp(ref.z, 0, sz - 1)
    local candidates = {}
    local scanned, marked_skip, unreachable = 0, 0, 0
    for x = x1, x2 do
        for y = y1, y2 do
            local pos = { x = x, y = y, z = z }
            local tt = dfhack.maps.getTileType(pos)
            if is_tree_trunk(pos, tt) then
                scanned = scanned + 1
                local flags = dfhack.maps.getTileFlags(pos)
                local plant = dfhack.maps.getPlantAtTile(pos)
                if not flags.hidden and plant then
                    if dfhack.designations.isMarkedPlant and dfhack.designations.isMarkedPlant(plant) then
                        marked_skip = marked_skip + 1
                    else
                        local ok_reach = true
                        if check_reach then ok_reach = util.reachable_from_fort(pos) end
                        if not ok_reach then
                            unreachable = unreachable + 1
                        else
                            local dx, dy = x - ref.x, y - ref.y
                            candidates[#candidates + 1] = { pos = pos, plant = plant, dist = dx * dx + dy * dy }
                        end
                    end
                end
            end
        end
    end
    table.sort(candidates, function(a, b)
        if a.dist ~= b.dist then return a.dist < b.dist end
        if a.pos.y ~= b.pos.y then return a.pos.y < b.pos.y end
        return a.pos.x < b.pos.x
    end)
    local chosen = {}
    for i = 1, math.min(count, #candidates) do
        local c = candidates[i]
        if dry then
            chosen[#chosen + 1] = { x = c.pos.x, y = c.pos.y, z = c.pos.z }
        else
            local okm, merr = pcall(dfhack.designations.markPlant, c.plant)
            if okm then
                chosen[#chosen + 1] = { x = c.pos.x, y = c.pos.y, z = c.pos.z }
            end
        end
    end
    local remaining = math.max(0, #candidates - #chosen)
    local low_tree = warn_remaining > 0 and remaining < warn_remaining
    if #chosen < count then
        if scanned == 0 then
            ctx.warn(('no tree trunks found in scanned area (radius %d around %d,%d,%d); this embark/area may have no trees'):format(radius, ref.x, ref.y, z))
        else
            ctx.warn(('only found %d of %d requested reachable unmarked trees (already marked %d, unreachable %d)'):format(#chosen, count, marked_skip, unreachable))
        end
    end
    if low_tree then
        ctx.warn(('only %d unmarked reachable tree trunk(s) remain in the scanned area (warning threshold %d); consider rationing trees/wood before more chopping'):format(remaining, warn_remaining))
    end
    local revealed = nil
    if not dry and #chosen > 0 then
        revealed = util.auto_reveal(args, chosen[1])
    end
    return {
        requested = count,
        designated = #chosen,
        dry_run = dry,
        reference = { x = ref.x, y = ref.y, z = z },
        radius = radius,
        tree_trunks_scanned = scanned,
        already_marked = marked_skip,
        unreachable = unreachable,
        remaining_unmarked_reachable = remaining,
        low_tree_warning = low_tree,
        low_tree_threshold = warn_remaining,
        reachability_checked = check_reach,
        revealed = revealed,
        trees = chosen,
    }
end

M["designate.list"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local sx, sy, sz = dfhack.maps.getTileSize()
    local function opt_bound(name, default, maxv)
        if args[name] == nil then return default end
        local v, e = util.integer(args[name], name, { min = 0, max = maxv })
        if not v then return nil, e end
        return v
    end
    local x1, xe = opt_bound('x1', 0, sx - 1); if not x1 then return nil, xe end
    local y1, ye = opt_bound('y1', 0, sy - 1); if not y1 then return nil, ye end
    local z1, ze = opt_bound('z1', 0, sz - 1); if not z1 then return nil, ze end
    local x2, xe2 = opt_bound('x2', sx - 1, sx - 1); if not x2 then return nil, xe2 end
    local y2, ye2 = opt_bound('y2', sy - 1, sy - 1); if not y2 then return nil, ye2 end
    local z2, ze2 = opt_bound('z2', sz - 1, sz - 1); if not z2 then return nil, ze2 end
    local p1 = { x = math.min(x1, x2), y = math.min(y1, y2), z = math.min(z1, z2) }
    local p2 = { x = math.max(x1, x2), y = math.max(y1, y2), z = math.max(z1, z2) }
    local limit, sle = util.integer(args.sample_limit or 30, 'sample_limit', { min = 0, max = 5000 })
    if not limit then return nil, sle end
    local total = (p2.x - p1.x + 1) * (p2.y - p1.y + 1) * (p2.z - p1.z + 1)
    if total > 600000 then return nil, 'designation scan too large; restrict bounds' end
    local counts, samples = {}, {}
    for z = p1.z, p2.z do
        for x = p1.x, p2.x do
            for y = p1.y, p2.y do
                local pos = { x = x, y = y, z = z }
                local flags = dfhack.maps.getTileFlags(pos)
                if flags then
                    local dig = tostring(df.tile_dig_designation[flags.dig])
                    local is_plant = false
                    local plant = dfhack.maps.getPlantAtTile(pos)
                    if plant and dfhack.designations.isMarkedPlant and dfhack.designations.isMarkedPlant(plant) then is_plant = true end
                    local smooth = flags.smooth or 0
                    if dig ~= 'No' then counts.dig = (counts.dig or 0) + 1 end
                    if is_plant then counts.chop = (counts.chop or 0) + 1 end
                    if smooth == 1 then counts.smooth = (counts.smooth or 0) + 1 end
                    if smooth == 2 then counts.engrave = (counts.engrave or 0) + 1 end
                    if (dig ~= 'No' or is_plant or smooth > 0) and #samples < limit then
                        samples[#samples + 1] = { x = x, y = y, z = z, dig = dig, chop = is_plant or nil, smooth = smooth > 0 and smooth or nil }
                    end
                end
            end
        end
    end
    return { counts = counts, samples = samples, scanned = total }
end

local DESIGNATION_JOBS = {}
for _, name in ipairs({ 'Dig', 'CarveUpwardStaircase', 'CarveDownwardStaircase', 'CarveUpDownStaircase',
    'CarveRamp', 'DigChannel', 'RemoveStairs', 'RemoveConstruction', 'FellTree', 'GatherPlants', 'SmoothWall', 'SmoothFloor',
    'DetailWall', 'DetailFloor', 'CarveFortification' }) do
    DESIGNATION_JOBS[df.job_type[name]] = true
end

-- One "p:Type" (still marked or being worked) or "-:Type" per tile, in a fixed
-- order. Undiscovered tiles show "?" for the type.
M["designate.progress"] = function(args, ctx)
    local okf, errf = util.require_fort()
    if not okf then return nil, errf end
    local p1, p2 = parse_bounds(args)
    if not p1 then return nil, p2 end
    local total = (p2.x - p1.x + 1) * (p2.y - p1.y + 1) * (p2.z - p1.z + 1)
    if total > 5000 then return nil, ('rectangle too large (%d tiles; limit 5000)'):format(total) end
    local working = {}
    for _, j in utils.listpairs(df.global.world.jobs.list) do
        if DESIGNATION_JOBS[j.job_type] then working[('%d,%d,%d'):format(j.pos.x, j.pos.y, j.pos.z)] = true end
    end
    local tiles, remaining = {}, 0
    for z = p1.z, p2.z do
        for x = p1.x, p2.x do
            for y = p1.y, p2.y do
                local flags = dfhack.maps.getTileFlags(x, y, z)
                if not flags then return nil, ('no map tile at %d,%d,%d'):format(x, y, z) end
                local pending = flags.dig ~= df.tile_dig_designation.No or flags.smooth ~= 0
                    or working[('%d,%d,%d'):format(x, y, z)] == true
                if pending then remaining = remaining + 1 end
                local kind = flags.hidden and '?' or tostring(df.tiletype[dfhack.maps.getTileType(x, y, z)])
                tiles[#tiles + 1] = (pending and 'p:' or '-:') .. kind
            end
        end
    end
    return { remaining = remaining, tiles = tiles }
end

M._meta = {
    ["designate.rect"] = { read = false, description = "Designate a map rectangle (x1..z2 corners, or x,y,z,width,height on one level): mine, channel, stairs, ramp, chop, gather, smooth, engrave, fortification (arrow slits in a smoothed wall), remove_construction (take down built walls, floors, stairs...; cancels unbuilt ones at once), clear; supports priority (1-7; default 3 for main digs, 7 for general rock/ore, 1 for emergencies), dig preflight warnings (MINE labor + pickaxes), refuses digs and removals close to visible water or magma unless confirm=true, dry_run and reachability validation", params = { "mode", "x1", "y1", "z1", "x2", "y2", "z2", "x", "y", "z", "width", "height", "dry_run", "confirm", "check_reachability", "priority=3", "auto_reveal", "sample_limit" } },
    ["designate.trees"] = { read = false, description = "Cut down N reachable unmarked trees nearest to x/y/z (or fort center); reports remaining reachable trees and warns when below warn_remaining (rationing); clear warning when area/embark has no trees", params = { "count=1", "x", "y", "z", "radius=100", "dry_run", "check_reachability=true", "warn_remaining=5" } },
    ["designate.gather"] = { read = false, description = "Designate gathering N nearest reachable unmarked shrubs (fruits/plants) to x/y/z or fort center; reports remaining and handles no shrubs clearly", params = { "count=1", "x", "y", "z", "radius=100", "dry_run", "check_reachability=true" } },
    ["designate.progress"] = { read = true, description = "How much of a rectangle is still marked or being worked (used by turn.py's wait for=$room)", params = { "x1", "y1", "z1", "x2", "y2", "z2" } },
    ["designate.list"] = { read = true, description = "List/count current designations in bounds", params = { "x1,y1,z1,x2,y2,z2", "sample_limit" } },
}

return M
