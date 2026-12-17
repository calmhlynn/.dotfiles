local settings = require("lib.settings")
local control = require("lib.control")
local report = require("lib.report")
local schedule = require("lib.schedule")
local monitor = {}

local function startWatcher(host, args, worker, now)
    local command = {
        "rex",
        "--autostart=false",
        "-S",
        host,
        "do",
        settings.script,
        "--all",
        "--fail-fast",
        "mode=watch",
        "host=" .. host,
    }
    settings.appendOptions(command, args)
    worker.child = assert(rex.exec.start(command))
    worker.started = now
end

local function updateWatcher(host, args, worker, now)
    if not worker.child then
        if now >= worker.retryAt then
            startWatcher(host, args, worker, now)
        end
        return
    end
    if worker.child:running() then
        if now - worker.started >= 60 then
            worker.delay = 5
        end
        return
    end

    local result = worker.child:wait()
    print(host, "watcher exited, retry in seconds", worker.delay)
    if result and result.stderr then
        print(result.stderr:sub(-512))
    end
    worker.child = nil
    worker.retryAt = now + worker.delay
    worker.delay = math.min(300, worker.delay * 2)
end

-- A failed report must not stop collection.
local function writeReport(hosts, due)
    local ok, result = pcall(report.write, hosts, due)
    print(ok and "report" or "report failed", result or "no activity")
    local started, err = pcall(report.review, hosts, due)
    if not started then
        print("review failed", err)
    end
end

function monitor.run(args)
    local hosts = settings.hosts(args)
    local reportAt = settings.reportTime(args)
    local workers = {}
    for _, host in ipairs(hosts) do
        workers[host] = { delay = 5, retryAt = 0 }
    end

    local session
    if args.managed then
        session = assert(control.status().session, "Monitor session missing")
        args.exclude = args.exclude and (args.exclude .. "," .. session) or session
    end
    local deadline = args.seconds and os.time() + tonumber(args.seconds)
    local nextStatus = 0

    local due = schedule.previous(reportAt, os.time())
    if not report.exists(due) then
        writeReport(hosts, due)
    end
    due = schedule.following(reportAt, os.time())

    -- Rex owns the child processes until this top-level script returns.
    while not deadline or os.time() < deadline do
        if session and control.shouldStop(session) then
            break
        end
        local now = os.time()
        for host, worker in pairs(workers) do
            updateWatcher(host, args, worker, now)
        end
        if now >= due then
            writeReport(hosts, due)
            due = schedule.following(reportAt, now)
        end
        if session and now >= nextStatus then
            control.report(session, workers, due)
            nextStatus = now + 3
        end
        rex.sleep(1)
    end
    if session then
        control.finish(session)
        local terminal = rex.block()
        if terminal then
            terminal:close()
        end
    end
end

return monitor
