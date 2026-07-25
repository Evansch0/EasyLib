local MAX_SUBSCRIBERS = 16
local MAX_SUBSYSTEM_BYTES = 64

local function problem(code, path, expected)
    return {
        code = code,
        expected = expected,
        path = path,
    }
end

return function(core)
    local dispatcher = {}
    local failure_count = 0
    local started = false
    local subscribers = {}
    local subscribers_by_name = {}

    local function remove_subscriber(subscriber)
        if not subscriber.active then
            return false
        end
        subscriber.active = false
        subscribers_by_name[subscriber.subsystem] = nil
        for index, candidate in ipairs(subscribers) do
            if candidate == subscriber then
                table.remove(subscribers, index)
                break
            end
        end
        return true
    end

    local function log_failure(subsystem, failure)
        failure_count = failure_count + 1
        local message = string.format(
            "[easier globalstep dispatcher] " ..
                "subsystem=%s failures=%d error_type=%s",
            subsystem,
            failure_count,
            type(failure)
        )
        pcall(core.log, "error", message)
    end

    local function run_globalstep(dtime)
        local snapshot = {}
        for index, subscriber in ipairs(subscribers) do
            snapshot[index] = subscriber
        end
        for _, subscriber in ipairs(snapshot) do
            if subscriber.active then
                local called, failure = pcall(subscriber.handler, dtime)
                if not called then
                    log_failure(subscriber.subsystem, failure)
                    remove_subscriber(subscriber)
                end
            end
        end
    end

    local function start()
        if started then
            return true
        end
        if type(core.register_globalstep) ~= "function" then
            return nil, problem(
                "unsupported",
                "core.register_globalstep",
                "load-time globalstep registration"
            )
        end
        local registered = pcall(core.register_globalstep, run_globalstep)
        if not registered then
            return nil, problem(
                "engine_registration",
                "core.register_globalstep",
                "successful shared globalstep registration"
            )
        end
        started = true
        return true
    end

    function dispatcher.subscribe(subsystem, handler)
        if type(subsystem) ~= "string" or subsystem == "" or
            #subsystem > MAX_SUBSYSTEM_BYTES or
            not string.match(subsystem, "^[a-z][a-z0-9_]*$") then
            error("globalstep subsystem must be a bounded identifier", 2)
        end
        if type(handler) ~= "function" then
            error("globalstep handler must be a function", 2)
        end
        if subscribers_by_name[subsystem] then
            error("duplicate globalstep subsystem", 2)
        end
        if #subscribers >= MAX_SUBSCRIBERS then
            error("globalstep subscriber limit reached", 2)
        end

        local ready, start_problem = start()
        if not ready then
            return nil, start_problem
        end

        local subscriber = {
            active = true,
            handler = handler,
            subsystem = subsystem,
        }
        local token = {}

        function token.disable()
            return remove_subscriber(subscriber)
        end

        function token.is_active()
            return subscriber.active
        end

        subscribers[#subscribers + 1] = subscriber
        subscribers_by_name[subsystem] = subscriber
        return token
    end

    return dispatcher
end
