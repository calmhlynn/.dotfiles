local schedule = {}

function schedule.parse(value)
    local hour, minute = tostring(value or ""):match("^%s*(%d%d?):(%d%d)%s*$")
    hour, minute = tonumber(hour), tonumber(minute)
    if not hour or hour > 23 or minute > 59 then
        return nil
    end
    return string.format("%02d:%02d", hour, minute)
end

local function occurrence(at, now, dayOffset)
    local date = os.date("*t", now)
    return os.time({
        year = date.year,
        month = date.month,
        day = date.day + dayOffset,
        hour = tonumber(at:sub(1, 2)),
        min = tonumber(at:sub(4, 5)),
        sec = 0,
    })
end

function schedule.previous(at, now)
    local today = occurrence(at, now, 0)
    return today <= now and today or occurrence(at, now, -1)
end

function schedule.following(at, now)
    local today = occurrence(at, now, 0)
    return today > now and today or occurrence(at, now, 1)
end

return schedule
