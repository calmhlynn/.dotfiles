local snapshot = require("lib.snapshot")
local state = {}

local function appName(name)
    if type(name) == "string" and #name <= 32 and name:match("^[%w_.+-]+$") then
        return name
    end
    return "unknown"
end

function state.project(block, path, projects)
    if type(path) ~= "string" then
        return
    end
    block.project = nil
    for part in path:gsub("\\", "/"):gmatch("[^/]+") do
        if projects[part] and part:match("^[%w_.-]+$") then
            block.project = part
        end
    end
end

function state.foreground(block, process, options, record)
    process = process or {}
    state.project(block, process.cwd, options.projects)
    local app = appName(process.name)
    if block.pid == process.pid and block.app == app then
        return
    end

    snapshot.flush(block, record)
    block.pid = process.pid
    block.app = app
    snapshot.reset(block, options)
    if options.tools[app] or options.screens[app] then
        record(block, app, "seen")
    end
end

-- Each OSC 7501 child has its own timeline, even when the parent is idle.
function state.status(block, event, record)
    local report = event.record
    if not report then
        return
    end

    local id = event.id or ""
    local app = appName(report.app or report.effective_app)
    local previous = block.jobs[id]
    if previous and previous.app ~= app then
        previous = nil
    end
    if previous and previous.state == report.state and previous.kind == report.kind then
        return
    end

    local started = previous and previous.started
    local details = { kind = report.kind }
    if report.state == "working" or report.state == "blocked" then
        started = started or os.time()
    elseif report.state == "done" or report.state == "error" or report.state == "idle" then
        if report.state == "idle" and not started then
            block.jobs[id] = nil
            return
        end
        if started then
            details.elapsed = math.max(0, os.time() - started)
        end
        started = nil
    else
        return
    end

    record(block, app, report.state, details)
    block.jobs[id] = { app = app, state = report.state, kind = report.kind, started = started }
end

return state
