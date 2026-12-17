local config = require("config")
local settings = require("lib.settings")
local journal = require("lib.journal")
local query = require("lib.query")
local schedule = require("lib.schedule")
local report = {}

local function add(groups, rows, event)
    local key = table.concat({ event.host, event.block, event.project or "", event.app }, "/")
    local row = groups[key]
    if not row then
        row = {
            host = event.host,
            block = event.block:sub(-6),
            project = event.project or "-",
            app = event.app,
            first = event.stamp,
            worked = 0,
            done = 0,
            failed = 0,
        }
        groups[key] = row
        table.insert(rows, row)
    end
    row.last = event.stamp
    row.state = event.state
    row.worked = row.worked + (tonumber(event.elapsed) or 0)
    row.done = row.done + (event.state == "done" and 1 or 0)
    row.failed = row.failed + (query.failed(event) and 1 or 0)
end

-- A report covers the day before its due time, which spans two journal files.
local function collect(hosts, due)
    local from = schedule.following(os.date("%H:%M", due), due - 90000)
    local first, last = os.date("%Y-%m-%d %H:%M:%S", from), os.date("%Y-%m-%d %H:%M:%S", due)
    local groups, rows, failures = {}, {}, {}
    for _, host in ipairs(hosts) do
        for _, date in ipairs({ first:sub(1, 10), last:sub(1, 10) }) do
            journal.read(host, date, function(event)
                event.stamp = date .. " " .. event.time
                if event.stamp < first or event.stamp >= last then
                    return
                end
                add(groups, rows, event)
                if query.failed(event) then
                    table.insert(failures, event)
                end
            end)
        end
    end
    return rows, failures, first, last
end

local function duration(seconds)
    if seconds < 60 then
        return seconds .. "s"
    end
    local minutes = math.floor(seconds / 60)
    return minutes < 60 and minutes .. "m"
        or string.format("%dh %dm", math.floor(minutes / 60), minutes % 60)
end

local function render(rows, failures, first, last)
    local lines = {
        "# Daily Report " .. last:sub(1, 10),
        "",
        "Period: " .. first:sub(1, 16) .. " to " .. last:sub(1, 16),
        "",
        "| Host | Block | Project | App | First | Last | Worked | Done | Failed | Last state |",
        "|---|---|---|---|---|---|---|---|---|---|",
    }
    for _, row in ipairs(rows) do
        table.insert(lines, "| " .. table.concat({
            row.host,
            row.block,
            row.project,
            row.app,
            row.first:sub(6, 16),
            row.last:sub(6, 16),
            duration(row.worked),
            row.done,
            row.failed,
            row.state,
        }, " | ") .. " |")
    end
    if #failures > 0 then
        table.insert(lines, "\n## Errors and failed exits\n")
        for _, event in ipairs(failures) do
            local code = event.exit_code and " (exit " .. event.exit_code .. ")" or ""
            table.insert(
                lines,
                string.format(
                    "- %s %s/%s %s: %s%s",
                    event.stamp,
                    event.host,
                    event.block:sub(-6),
                    event.app,
                    event.state,
                    code
                )
            )
        end
    end
    return table.concat(lines, "\n") .. "\n"
end

function report.path(due)
    return settings.root .. "/" .. os.date("%Y-%m-%d", due) .. ".md"
end

function report.exists(due)
    local file = io.open(report.path(due), "r")
    return file ~= nil and file:close() ~= nil
end

function report.write(hosts, due)
    local rows, failures, first, last = collect(hosts, due)
    if #rows == 0 then
        return nil
    end
    local path = report.path(due)
    local file = assert(io.open(path .. ".tmp", "w"))
    assert(file:write(render(rows, failures, first, last)))
    assert(file:close())
    assert(os.rename(path .. ".tmp", path))
    return path
end

-- The review takes minutes, so it runs apart from the collector and outlives a restart.
function report.review(hosts, due)
    return assert(rex.exec.start({
        "python3",
        settings.directory .. "scripts/review.py",
        "--hosts",
        table.concat(hosts, ","),
        "--to",
        tostring(due),
        "--retries",
        "3",
        "--min-activity",
        tostring(config.report.min_activity),
        "--output",
        report.path(due),
    }, { detach = true, stdout = false, stderr = false }))
end

return report
