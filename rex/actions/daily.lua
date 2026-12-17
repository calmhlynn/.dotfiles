local config = require("config")
local control = require("lib.control")
local query = require("lib.query")
local schedule = require("lib.schedule")
local settings = require("lib.settings")

local function register(name, title, args, run)
    rex.action({
        name = "daily_" .. name,
        title = title,
        category = "Daily Review",
        args = args,
        run = function(_, values)
            return run(values)
        end,
    })
end

-- Returns nil when nobody answers, so the configured defaults apply.
local function askReportTime()
    local title = "Daily report time (HH:MM)"
    while true do
        local answer, reason = rex.ui.input({ title = title, value = config.report.at })
        if not answer or schedule.parse(answer) then
            return answer, reason
        end
        title = "Use 24-hour time, for example 18:00"
    end
end

local function start(args)
    local current = control.status()
    if current.state ~= "stopped" then
        return current
    end

    local reason
    if not args.report_at then
        args.report_at, reason = askReportTime()
    end
    if reason ~= "cancelled" and not settings.hasHosts(args) then
        args.hosts, reason = rex.ui.input({
            title = "Hosts to watch",
            placeholder = "dev,build",
        })
    end
    if reason == "cancelled" then
        return { state = "cancelled" }
    end
    return control.start(args)
end

register("start", "Start daily monitor", {
    report_at = "string?",
    hosts = "string?",
    projects = "string?",
    exclude = "string?",
    screens = "string?",
    interval = "number?",
    quiet = "number?",
}, start)

register("stop", "Stop daily monitor", {}, control.stop)
register("status", "Show daily monitor status", {}, control.status)

local function registerQuery(mode, title)
    register(mode, title, {
        hosts = "string?",
        host = "string?",
        app = "string?",
        date = "string?",
        limit = "number?",
        block = mode == "inspect" and "string" or "string?",
    }, function(args)
        return query.run(mode, args)
    end)
end

registerQuery("digest", "Summarize daily activity")
registerQuery("timeline", "Show daily timeline")
registerQuery("failures", "List reported errors and failed exits")
registerQuery("inspect", "Inspect recorded activity for a block")
