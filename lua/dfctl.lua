-- DFHack entry point for dfctl: execute one JSON operation request.
-- Usage (inside container): dfhack-run dfctl <request-id>
local args = {...}
local id = args[1]
if not id then
    print('dfctl: missing request id')
    return
end

package.path = '/opt/df/dfhack-config/scripts/?.lua;/opt/df/dfhack-config/scripts/?/init.lua;'
    .. package.path

-- Operation modules are loaded once and stay until the game restarts.
local util = require('dfctl.util')
local run_dir = '/opt/df-run'
local req_path = ('%s/req-%s.json'):format(run_dir, id)
local res_path = ('%s/res-%s.json'):format(run_dir, id)

local function finish(resp)
    resp.id = id
    local ok, encoded = pcall(util.json.encode, resp)
    if not ok or type(encoded) ~= 'string' then
        encoded = util.json.encode({
            id = id,
            ok = false,
            error = 'failed to encode response: ' .. tostring(encoded),
        })
    end
    util.write_file(res_path, encoded .. '\n')
    print(('dfctl %s %s'):format(id, resp.ok and 'ok' or 'error'))
end

-- No request file means the host stopped waiting and removed it: do nothing,
-- and leave no reply behind.
local pending = io.open(req_path, 'r')
if not pending then
    print(('dfctl %s abandoned'):format(id))
    return
end
pending:close()

local ok_req, req = pcall(util.read_json, req_path)
if not ok_req or type(req) ~= 'table' then
    finish({ ok = false, error = 'cannot read request: ' .. tostring(req) })
    return
end

local opname = tostring(req.op or '')
local registry = require('dfctl.registry')
local op = registry.ops[opname]
if not op then
    -- guessed names are usually right about the first part, so list what it has
    local group, near = tostring(opname):match('^[^.]+'), {}
    for name in pairs(registry.ops) do
        if group and name:sub(1, #group + 1) == group .. '.' and not registry.ops[name].test_only then
            near[#near + 1] = name
        end
    end
    table.sort(near)
    finish({ ok = false, op = opname, error = 'unknown operation: ' .. opname
        .. (#near > 0 and ('; ' .. group .. ' has: ' .. table.concat(near, ', ')) or ' (core.catalog lists them)') })
    return
end

local test_mode = (os.getenv('DF_TEST_MODE') == '1')
if op.test_only and not test_mode then
    finish({ ok = false, op = opname, error = 'operation is only available in the disposable test profile' })
    return
end

-- An argument the operation does not read would be ignored without a word
-- (citizens_only= once listed citizens only), so refuse it before anything runs.
local unknown = registry.unknown_args(op, req.args or {})
if #unknown > 0 then
    finish({ ok = false, op = opname, error = ('unknown argument: %s (%s takes: %s)'):format(
        table.concat(unknown, ', '), opname, #(op.params or {}) > 0 and table.concat(op.params, ', ') or 'none') })
    return
end

local ctx = {
    id = id,
    op = opname,
    meta = op,
    test_mode = test_mode,
    warnings = {},
}
function ctx.warn(msg)
    ctx.warnings[#ctx.warnings + 1] = tostring(msg)
end

local started = os.clock()
local packed = table.pack(xpcall(function()
    return op.run(req.args or {}, ctx)
end, debug.traceback))

local resp = { op = opname }
if not packed[1] then
    resp.ok = false
    local tb = tostring(packed[2])
    resp.error = tb:match('^([^\n]*)') or tb
    resp.trace = tb
else
    local data, err, details = packed[2], packed[3], packed[4]
    if data == nil then
        resp.ok = false
        resp.error = tostring(err or 'operation failed')
        if details ~= nil then resp.details = details end
    elseif type(data) == 'table' and data.ok == false and data.error ~= nil and data.data == nil then
        resp.ok = false
        resp.error = tostring(data.error)
        if data.details ~= nil then resp.details = data.details end
    else
        resp.ok = true
        resp.data = data
    end
end
if #ctx.warnings > 0 then resp.warnings = ctx.warnings end
resp.elapsed_ms = math.floor((os.clock() - started) * 1000 + 0.5)
finish(resp)
