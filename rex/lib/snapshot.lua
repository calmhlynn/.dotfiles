local snapshot = {}

-- Retain only a change detector in memory. Never send terminal text to the journal.
local function fingerprint(id)
    local terminal = rex.block(id)
    if not terminal then
        return nil
    end

    local screen = terminal:format({
        area = { from = { tag = "active", x = 0, y = 0 } },
        trim = true,
        max_bytes = 32768,
    })
    if not screen or screen.eof == false or not screen.content then
        return nil
    end

    local hash = 0
    for index = 1, #screen.content do
        hash = (hash * 31 + screen.content:byte(index)) % 2147483647
    end
    return hash
end

function snapshot.flush(block, record)
    if block.pending then
        record(block, block.app, "screen_changed")
        block.pending = nil
    end
end

function snapshot.reset(block, options)
    block.hash = nil
    block.delay = options.interval
    block.due = options.screens[block.app] and os.time() or nil
end

local function sample(block, options, now)
    local hash = fingerprint(block.id)
    if hash and block.hash and hash ~= block.hash then
        block.pending = now + options.quiet
        block.delay = options.interval
    elseif not hash or block.hash then
        block.delay = math.min(options.maximum, block.delay * 2)
    end
    block.hash = hash or block.hash
    block.due = now + block.delay
end

function snapshot.start(blocks, options, record)
    if not next(options.screens) then
        return
    end

    rex.every(1, function()
        local now = os.time()
        for _, block in pairs(blocks) do
            if block.due and now >= block.due then
                sample(block, options, now)
            end
            if block.pending and now >= block.pending then
                snapshot.flush(block, record)
            end
        end
    end)
end

return snapshot
