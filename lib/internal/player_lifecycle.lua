local MAX_SUBSCRIBERS = 32
local MAX_SUBSYSTEM_BYTES = 64

local function safe_player_name(player)
    if player == nil then
        return nil
    end
    local accessed, method = pcall(function()
        return player.get_player_name
    end)
    if not accessed or type(method) ~= "function" then
        return nil
    end
    local called, name = pcall(method, player)
    if not called or type(name) ~= "string" or name == "" then
        return nil
    end
    return name
end

return function(core)
    local failure_count = 0
    local lifecycle = {}
    local subscribers = {}
    local subscribers_by_name = {}

    local function log_failure(subsystem, failure)
        failure_count = failure_count + 1
        local message = string.format(
            "[easier player lifecycle] subsystem=%s failures=%d error_type=%s",
            subsystem,
            failure_count,
            type(failure)
        )
        pcall(core.log, "error", message)
    end

    local function leave_player(player, timed_out)
        local player_name = safe_player_name(player)
        if not player_name then
            return
        end
        local subscriber_count = #subscribers
        for index = 1, subscriber_count do
            local subscriber = subscribers[index]
            local called, failure = pcall(
                subscriber.handler,
                player,
                player_name,
                timed_out == true
            )
            if not called then
                log_failure(subscriber.subsystem, failure)
            end
        end
    end

    function lifecycle.subscribe(subsystem, handler)
        if type(subsystem) ~= "string" or subsystem == "" or
            #subsystem > MAX_SUBSYSTEM_BYTES or
            not string.match(subsystem, "^[a-z][a-z0-9_]*$") then
            error("player lifecycle subsystem must be a bounded identifier", 2)
        end
        if type(handler) ~= "function" then
            error("player lifecycle handler must be a function", 2)
        end
        if subscribers_by_name[subsystem] then
            error("duplicate player lifecycle subsystem", 2)
        end
        if #subscribers >= MAX_SUBSCRIBERS then
            error("player lifecycle subscriber limit reached", 2)
        end
        local subscriber = {
            handler = handler,
            subsystem = subsystem,
        }
        subscribers[#subscribers + 1] = subscriber
        subscribers_by_name[subsystem] = subscriber
    end

    core.register_on_leaveplayer(leave_player)
    return lifecycle
end
