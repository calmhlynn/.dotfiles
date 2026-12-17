local settings = require("lib.settings")
local control = { label = "rex-daily-monitor" }

local function filePath(session, suffix)
    assert(session:match("^session:[%w-]+$"), "Expected a Rex session ID")
    return settings.root .. "/" .. session:sub(9) .. suffix
end

function control.report(session, workers, due)
    local subscriptions = {}
    for host, worker in pairs(workers) do
        subscriptions[host] = worker.child and "running" or "retrying"
    end
    local path = filePath(session, ".status")
    local file = assert(io.open(path .. ".tmp", "w"))
    assert(file:write(rex.json.encode({
        updated = os.time(),
        subscriptions = subscriptions,
        next_report = os.date("%Y-%m-%d %H:%M", due),
    })))
    assert(file:close())
    assert(os.rename(path .. ".tmp", path))
end

function control.shouldStop(session)
    local file = io.open(filePath(session, ".stop"), "r")
    if not file then
        return false
    end
    file:close()
    return true
end

function control.finish(session)
    os.remove(filePath(session, ".stop"))
    os.remove(filePath(session, ".status"))
end

function control.status()
    local list = assert(rex.call("session.list"))
    for _, session in ipairs(list.sessions or {}) do
        if session.label == control.label then
            local id = session.session_id
            local file = io.open(filePath(id, ".status"), "r")
            if not file then
                local blocks =
                    rex.exec({ "rex", "--autostart=false", "block", "ls", "-q", "-s", id })
                if blocks and blocks.ok and not blocks.stdout:match("%S") then
                    return { state = "stopped", session = id }
                end
                return { state = "unconfirmed", session = id }
            end

            local data = rex.json.decode(file:read("*a"))
            file:close()
            data.session = id
            data.state = "running"
            if os.time() - data.updated > 15 then
                data.state = "stale"
            end
            if control.shouldStop(id) then
                data.state = "stopping"
            end
            return data
        end
    end
    return { state = "stopped" }
end

function control.stop()
    local status = control.status()
    if status.state == "running" then
        -- Never close a session by label. Only our worker reads this request.
        local file = assert(io.open(filePath(status.session, ".stop"), "w"))
        assert(file:close())
        status.state = "stopping"
    end
    return status
end

function control.start(args)
    local current = control.status()
    if current.state ~= "stopped" then
        return current
    end

    local hosts = settings.hosts(args)
    local reportAt = settings.reportTime(args)
    settings.watchOptions(args)
    require("lib.journal").ensureWritable(hosts[1])
    -- Rex can keep the empty session after its last block exits.
    local command = { "rex", "--autostart=false" }
    if current.session then
        table.insert(command, "run")
        table.insert(command, "-s")
        table.insert(command, current.session)
    else
        table.insert(command, "new")
        table.insert(command, control.label)
    end
    local arguments = {
        "--json",
        "--shell=none",
        "--env",
        "REX_DAILY_DIR=" .. settings.root,
        "--",
        "rex",
        "do",
        settings.script,
        "mode=monitor",
        "managed=true",
        "hosts=" .. table.concat(hosts, ","),
        "report_at=" .. reportAt,
    }
    for _, argument in ipairs(arguments) do
        table.insert(command, argument)
    end
    settings.appendOptions(command, args)
    local result = assert(rex.exec(command))
    assert(result.ok, result.stderr)
    return {
        state = "starting",
        session = current.session or rex.json.decode(result.stdout).session_id,
        hosts = hosts,
        report_at = reportAt,
    }
end

return control
