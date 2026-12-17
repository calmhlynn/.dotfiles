local settings = require("lib.settings")
local journal = require("lib.journal")
local query = {}

function query.failed(event)
    return event.state == "error"
        or (
            event.state == "child_exit"
            and type(event.exit_code) == "number"
            and event.exit_code ~= 0
        )
end

local function updateDigest(groups, rows, event)
    local key = table.concat({ event.host, event.block, event.project or "", event.app }, "/")
    local group = groups[key]
    if not group then
        group = {
            host = event.host,
            block = event.block,
            project = event.project,
            app = event.app,
            first = event.time,
            counts = {},
        }
        groups[key] = group
        table.insert(rows, group)
    end

    group.time = event.time
    group.last = event.state
    group.counts[event.state] = (group.counts[event.state] or 0) + 1
    if query.failed(event) then
        group.last_error = event.time
    end
    if event.state == "child_exit" then
        group.exit_code = event.exit_code
    end
end

local function latest(rows, limit)
    -- Preserve journal order when several transitions share the same second.
    local sequence = {}
    for index, row in ipairs(rows) do
        sequence[row] = index
    end
    table.sort(rows, function(left, right)
        if left.time == right.time then
            return sequence[left] < sequence[right]
        end
        return left.time < right.time
    end)

    local selected = {}
    for index = math.max(1, #rows - limit + 1), #rows do
        table.insert(selected, rows[index])
    end
    return selected
end

function query.run(mode, args)
    local date = args.date or os.date("%Y-%m-%d")
    local limit = tonumber(args.limit or 40)
    assert(limit and limit >= 1 and limit <= 200 and limit % 1 == 0, "Use limit=1..200")
    if mode == "inspect" then
        assert(args.block, "Provide the full block ID")
    end

    local result = { date = date, events = 0, invalid = 0, unavailable = {} }
    local groups, rows = {}, {}
    local function visit(event)
        if args.block and event.block ~= args.block then
            return
        end
        if args.app and event.app ~= args.app then
            return
        end
        if mode == "failures" and not query.failed(event) then
            return
        end

        result.events = result.events + 1
        if mode == "digest" then
            updateDigest(groups, rows, event)
        else
            table.insert(rows, event)
        end
    end

    for _, host in ipairs(settings.hosts(args)) do
        local invalid = journal.read(host, date, visit)
        if invalid then
            result.invalid = result.invalid + invalid
        else
            table.insert(result.unavailable, host)
        end
    end
    result.rows = latest(rows, limit)
    result.omitted = #rows - #result.rows
    return result
end

return query
