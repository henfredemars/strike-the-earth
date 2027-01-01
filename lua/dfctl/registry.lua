-- Operation registry. Each module returns a table of { ["name.op"] = { ... } }.
local M = { ops = {} }

local modules = {
    'dfctl.ops.core',
    'dfctl.ops.ui',
}

local loaded = {}

local function load_module(name)
    if loaded[name] then return loaded[name] end
    local ok, mod = pcall(require, name)
    if not ok then
        local pat = name:gsub('%.', function(c) return '%' .. c end)
        if tostring(mod):match("module '" .. pat .. "' not found") then
            loaded[name] = {}
            return {}
        end
        error(mod)
    end
    loaded[name] = mod
    return mod
end

local function register(mod)
    local metas = type(mod._meta) == 'table' and mod._meta or {}
    for name, op in pairs(mod) do
        if not tostring(name):match('^_') then
            if type(op) == 'function' then
                op = { run = op, description = '', read = false, player_equivalent = true }
            end
            if type(op) == 'table' and type(op.run) == 'function' then
                local meta = metas[name]
                if meta then
                    for k, v in pairs(meta) do op[k] = v end
                end
                op.name = name
                M.ops[name] = op
            end
        end
    end
end

for _, name in ipairs(modules) do
    register(load_module(name))
end

-- Optional additional modules are added here as they are implemented.
for _, name in ipairs({
    'dfctl.ops.world',
    'dfctl.ops.memorial',
    'dfctl.ops.secure',
    'dfctl.ops.justice',
    'dfctl.ops.units',
    'dfctl.ops.designate',
    'dfctl.ops.stockpile',
    'dfctl.ops.zone',
    'dfctl.ops.build',
    'dfctl.ops.jobs',
    'dfctl.ops.items',
    'dfctl.ops.military',
    'dfctl.ops.nobles',
    'dfctl.ops.workshop',
    'dfctl.ops.test',
    'dfctl.ops.fort',
    'dfctl.ops.trade',
    'dfctl.ops.petitions',
    'dfctl.ops.diplomacy',
    'dfctl.ops.kitchen',
    'dfctl.ops.attention',
    'dfctl.ops.plan',
}) do
    local ok, mod = pcall(load_module, name)
    if not ok then error(mod) end
    register(mod)
end

-- Argument names from a catalog entry such as "width=3", "rows (first time)" or
-- "x1,y1,z1 OR x,y,z,radius".
local function declared(op)
    local names = { auto_reveal = true }
    for _, param in ipairs(op.params or {}) do
        local bare = tostring(param):gsub('%b()', ''):gsub('=.*', ''):gsub(' OR ', ',')
        for name in bare:gmatch('[%a_][%w_]*') do names[name] = true end
    end
    if names.x then names.pos = true end -- pos={x,y,z} stands for x, y and z
    return names
end

function M.unknown_args(op, args)
    local out = {}
    if op.open_args then return out end
    local names = declared(op)
    for key in pairs(args) do
        if not names[key] then out[#out + 1] = tostring(key) end
    end
    table.sort(out)
    return out
end

return M
