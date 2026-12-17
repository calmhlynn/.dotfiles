local config = require("config")
local schedule = require("lib.schedule")
local settings = {}

local home = os.getenv("HOME") or os.getenv("USERPROFILE")
local stateHome = os.getenv("XDG_STATE_HOME") or home .. "/.local/state"
settings.root = os.getenv("REX_DAILY_DIR") or stateHome .. "/rex-daily"
settings.directory = debug.getinfo(1, "S").source:gsub("^@", ""):gsub("lib[/\\]settings.lua$", "")
settings.script = settings.directory .. "daily.lua"

function settings.asSet(value)
    local result = {}
    if type(value) == "table" then
        value = table.concat(value, ",")
    end
    for item in (value or ""):gmatch("[^,]+") do
        result[item] = true
    end
    return result
end

function settings.checkHost(host)
    assert(
        type(host) == "string" and #host <= 64 and host:match("^[%w_][%w_.-]*$"),
        "Use a Rex host label such as dev or build"
    )
    return host
end

function settings.hosts(args)
    local names = {}
    for host in pairs(settings.asSet(args.hosts or args.host or config.hosts)) do
        table.insert(names, settings.checkHost(host))
    end
    assert(#names > 0, "Specify hosts=dev,build or set hosts in config.lua")
    table.sort(names)
    return names
end

function settings.hasHosts(args)
    return next(settings.asSet(args.hosts or args.host or config.hosts)) ~= nil
end

function settings.reportTime(args)
    return assert(
        schedule.parse(args.report_at or config.report.at),
        "Use report_at=HH:MM in 24-hour time"
    )
end

function settings.watchOptions(args)
    local options = {
        interval = tonumber(args.interval or config.snapshot.interval),
        quiet = tonumber(args.quiet or config.snapshot.quiet),
        maximum = config.snapshot.maximum,
        screens = settings.asSet(args.screens or config.screens),
        projects = settings.asSet(args.projects or config.projects),
        exclude = settings.asSet(config.exclude),
        tools = settings.asSet(config.tools),
    }
    assert(
        options.interval and options.interval >= 1 and options.interval <= options.maximum,
        "Invalid interval"
    )
    assert(options.quiet and options.quiet >= 1, "Invalid quiet period")
    for id in pairs(settings.asSet(args.exclude)) do
        options.exclude[id] = true
    end
    local self = os.getenv("REX_BLOCK")
    if self then
        options.exclude[self] = true
    end
    return options
end

function settings.appendOptions(command, args)
    for _, name in ipairs({ "exclude", "projects", "screens", "interval", "quiet" }) do
        if args[name] ~= nil then
            table.insert(command, name .. "=" .. tostring(args[name]))
        end
    end
end

return settings
