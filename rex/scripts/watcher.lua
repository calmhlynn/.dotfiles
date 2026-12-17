local settings = require("lib.settings")
local journal = require("lib.journal")
local snapshot = require("lib.snapshot")
local state = require("lib.state")
local watcher = {}

local function scanSession(session, inspect)
    local view = rex.call("session.view", { session_id = session.session_id })
    for _, window in ipairs(view and view.windows or {}) do
        for _, layer in ipairs(window.layers or {}) do
            for _, item in ipairs(layer.blocks or {}) do
                if item.creator_name == "com.superlogical.terminal" then
                    inspect({ block_id = item.block_id, session_id = session.session_id })
                end
            end
        end
    end
end

function watcher.start(args)
    local host = settings.checkHost(args.host)
    local options = settings.watchOptions(args)
    local blocks = {}
    journal.ensureWritable(host)

    local function record(block, app, event, details)
        journal.record(host, block, app, event, details)
    end

    local function findBlock(context)
        local id = context.block_id
        if not id or options.exclude[id] or options.exclude[context.session_id] then
            return nil
        end
        if not blocks[id] then
            blocks[id] = { id = id, jobs = {} }
        end
        return blocks[id]
    end

    local function subscribe(name, handle)
        rex.on("terminal." .. name, function(context, event)
            local block = findBlock(context)
            if block then
                handle(block, event)
            end
        end)
    end

    subscribe("pwd_changed", function(block, event)
        state.project(block, event.pwd, options.projects)
    end)
    subscribe("process_changed", function(block, event)
        state.foreground(block, event.foreground, options, record)
    end)
    subscribe("program_status_changed", function(block, event)
        state.status(block, event, record)
    end)
    subscribe("program_status_removed", function(block, event)
        for _, id in ipairs(event.ids or {}) do
            block.jobs[id] = nil
        end
    end)
    subscribe("child_exited", function(block, event)
        snapshot.flush(block, record)
        block.due = nil
        record(block, block.child or "terminal", "child_exit", { exit_code = event.exit_code })
    end)
    rex.on("block_closed", function(context, event)
        local id = event.block_id or context.block_id
        if not blocks[id] then
            return
        end
        snapshot.flush(blocks[id], record)
        blocks[id] = nil
    end)

    local function inspect(context)
        local block = findBlock(context)
        if not block or block.app then
            return
        end
        local terminal = rex.block(block.id)
        local process = terminal and terminal:process({})
        if not process then
            return
        end
        block.child = process.child and process.child.name
        state.foreground(block, process.foreground, options, record)
    end

    -- Rex attaches --all streams after the script registers its handlers.
    rex.after(0.25, function()
        local list = rex.call("session.list")
        for _, session in ipairs(list and list.sessions or {}) do
            scanSession(session, inspect)
        end
    end)
    snapshot.start(blocks, options, record)
end

return watcher
