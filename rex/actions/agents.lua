local terminal = "com.superlogical.terminal"

local function reportsStatus(sessionId, block)
    if block.creator_name ~= terminal then
        return false
    end
    local status = rex.block.call(terminal, "program_status", {
        session_id = sessionId,
        block_id = block.block_id,
    })
    return status ~= nil and #(status.records or {}) > 0
end

local function addWindow(agents, sessionId, window)
    for _, layer in ipairs(window.layers or {}) do
        for _, block in ipairs(layer.blocks or {}) do
            if reportsStatus(sessionId, block) then
                table.insert(agents, {
                    session_id = sessionId,
                    window_id = window.window_id,
                    block_id = block.block_id,
                })
            end
        end
    end
end

-- Sidebar order: sessions, then tabs, then panes.
local function listAgents()
    local listed, err = rex.session.list({})
    if not listed then
        error(err, 0)
    end

    local agents = {}
    for _, session in ipairs(listed.sessions or {}) do
        local view, viewErr = rex.session.view({ session_id = session.session_id })
        if not view then
            error(viewErr, 0)
        end
        for _, window in ipairs(view.windows or {}) do
            addWindow(agents, session.session_id, window)
        end
    end
    return agents
end

local function position(agents, blockId)
    for index, agent in ipairs(agents) do
        if agent.block_id == blockId then
            return index
        end
    end
end

local function choose(agents, current, args)
    if args.index then
        return agents[args.index]
    end
    local step = args.step or 1
    if not current then
        return step > 0 and agents[1] or agents[#agents]
    end
    return agents[(current - 1 + step) % #agents + 1]
end

rex.action({
    name = "agent_focus",
    title = "Focus next agent",
    category = "Agents",
    args = { step = "integer?", index = "integer?" },
    run = function(ctx, args)
        local agents = listAgents()
        local agent = choose(agents, position(agents, ctx.block_id), args)
        if not agent then
            return
        end

        local _, err = rex.session.focus_block({
            session_id = agent.session_id,
            block_id = agent.block_id,
        })
        if err then
            error(err, 0)
        end
        rex.client.queue("session.select", {
            session_id = agent.session_id,
            window_id = agent.window_id,
        })
    end,
})
