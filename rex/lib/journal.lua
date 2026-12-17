local settings = require("lib.settings")
local journal = {}

local function filename(host, date)
    settings.checkHost(host)
    assert(date:match("^%d%d%d%d%-%d%d%-%d%d$"), "Use date=YYYY-MM-DD")
    return settings.root .. "/" .. host .. "-" .. date .. ".jsonl"
end

function journal.ensureWritable(host)
    local file = assert(io.open(filename(host, os.date("%Y-%m-%d")), "a"))
    assert(file:close())
end

function journal.record(host, block, app, state, details)
    local now = os.time()
    local row = details or {}
    row.time = os.date("%H:%M:%S", now)
    row.block = block.id
    row.project = block.project
    row.app = app
    row.state = state

    local file = assert(io.open(filename(host, os.date("%Y-%m-%d", now)), "a"))
    assert(file:write(rex.json.encode(row) .. "\n"))
    assert(file:close())
end

local function validEvent(event)
    if type(event) ~= "table" then
        return false
    end
    for _, key in ipairs({ "block", "time", "app", "state" }) do
        if type(event[key]) ~= "string" then
            return false
        end
    end
    return not event.project or type(event.project) == "string"
end

function journal.read(host, date, visit)
    local file = io.open(filename(host, date), "r")
    if not file then
        return nil
    end

    local invalid = 0
    for line in file:lines() do
        local ok, event = pcall(rex.json.decode, line)
        if ok and validEvent(event) then
            event.host = host
            visit(event)
        else
            invalid = invalid + 1
        end
    end
    file:close()
    return invalid
end

return journal
