-- Deterministic cooperative scheduler for testing the actual runner source.
local function newScheduler()
    local now, queue, errors = 0, {}, {}
    local sequence = 0
    local function enqueue(thread, at, args)
        sequence += 1
        queue[#queue + 1] = { thread = thread, at = at, sequence = sequence, args = args or {} }
    end
    local scheduler = {}
    local function resume(entry)
        if coroutine.status(entry.thread) == "dead" then return end
        local ok, delay = coroutine.resume(entry.thread, table.unpack(entry.args))
        if not ok then error(delay, 0) end
        if coroutine.status(entry.thread) ~= "dead" then
            enqueue(entry.thread, now + (tonumber(delay) or 0.01))
        end
    end
    scheduler.task = {}
    function scheduler.task.wait(seconds)
        return coroutine.yield(seconds or 0.01)
    end
    function scheduler.task.spawn(fn, ...)
        local thread = coroutine.create(fn)
        resume({ thread = thread, args = {...} })
        return thread
    end
    function scheduler.task.defer(fn, ...)
        local thread = coroutine.create(fn)
        enqueue(thread, now, {...})
        return thread
    end
    function scheduler.task.delay(seconds, fn, ...)
        local thread = coroutine.create(fn)
        enqueue(thread, now + seconds, {...})
        return thread
    end
    function scheduler.task.cancel(thread)
        if coroutine.status(thread) ~= "dead" then coroutine.close(thread) end
    end
    function scheduler.clock() return now end
    function scheduler.runFor(seconds)
        local finish = now + seconds
        local steps = 0
        while true do
            local best = nil
            for i, entry in ipairs(queue) do
                if entry.at <= finish and (not best or entry.at < queue[best].at or (entry.at == queue[best].at and entry.sequence < queue[best].sequence)) then best = i end
            end
            if not best then break end
            local entry = table.remove(queue, best)
            now = entry.at
            resume(entry)
            steps += 1
            assert(steps < 100000, "scheduler runaway")
        end
        now = finish
    end
    return scheduler
end

local function newSignal()
    local callbacks = {}
    local signal = {}
    function signal:Connect(fn)
        local connection = { Connected = true }
        callbacks[connection] = fn
        function connection:Disconnect() self.Connected = false callbacks[self] = nil end
        return connection
    end
    function signal:Fire(...)
        local snapshot = {}
        for connection, fn in pairs(callbacks) do snapshot[#snapshot + 1] = {connection, fn} end
        for _, entry in ipairs(snapshot) do if entry[1].Connected then entry[2](...) end end
    end
    return signal
end
