-- On-screen note of what the agent is doing, for a person watching.
--@ module = true
-- Written by the ui.agent_note operation (turn.py). Shows only on the plain map, takes no
-- input, and is switched off with: overlay disable agent-note.note  (or gui/control-panel).
local gui = require('gui')
local overlay = require('plugins.overlay')
local widgets = require('gui.widgets')

local KEY = 'dfctl-agent-note'
local WIDTH = 62

local function age(days)
    if days < 1 then return 'today' end
    if days < 14 then return ('%d day%s ago'):format(days, days == 1 and '' or 's') end
    if days < 56 then return ('%d weeks ago'):format(days // 7) end
    return ('%d months ago'):format(days // 28)
end

local function wrap(text, lines)
    local rows = {}
    for word in text:gmatch('%S+') do
        local row = rows[#rows]
        if row and #row + #word < WIDTH - 2 then rows[#rows] = row .. ' ' .. word
        else rows[#rows + 1] = word:sub(1, WIDTH - 2) end
    end
    while #rows > lines do table.remove(rows) end
    return rows
end

-- The rows to show, or nil when there is no note.
function lines()
    local note = dfhack.isMapLoaded() and dfhack.persistent.getSiteData(KEY)
    if not note then return nil end
    local out = {}
    if note.goal and note.goal ~= '' then
        local now = df.global.cur_year * 403200 + df.global.cur_year_tick
        out = wrap(('Agent goal (set %s): %s'):format(age((now - note.goal_tick) // 1200),
            dfhack.utf2df(note.goal)), 2)
    end
    if note.doing and note.doing ~= '' then
        for _, row in ipairs(wrap('Now: ' .. dfhack.utf2df(note.doing), 2)) do out[#out + 1] = row end
    end
    return #out > 0 and out or nil
end

NoteOverlay = defclass(NoteOverlay, overlay.OverlayWidget)
NoteOverlay.ATTRS{
    desc = 'Shows what the agent playing this fort is trying to do.',
    default_pos = { x = 20, y = 6 },  -- clear of the DIPLOMACY box at the left edge
    version = 2,  -- bumping this drops a saved position, so a moved default takes effect
    default_enabled = true,
    viewscreens = 'dwarfmode/Default',
    frame = { w = WIDTH, h = 6 },
    overlay_onupdate_max_freq_seconds = 1,
}

function NoteOverlay:init()
    self.rows = nil
    self:addviews{
        widgets.Panel{
            view_id = 'box',
            frame = { t = 0, l = 0 },
            frame_style = gui.MEDIUM_FRAME,
            frame_background = gui.CLEAR_PEN,
            visible = function() return self.rows ~= nil end,
            subviews = { widgets.Label{ view_id = 'text', text = '' } },
        },
    }
end

function NoteOverlay:overlay_onupdate()
    local rows = lines()
    if table.concat(rows or {}, '\n') == table.concat(self.rows or {}, '\n') then return end
    self.rows = rows
    if rows then
        self.subviews.box.frame.h = #rows + 2
        self.subviews.text:setText(table.concat(rows, '\n'))
        self:updateLayout()
    end
end

OVERLAY_WIDGETS = { note = NoteOverlay }
