local VALID_MODES = {
    handled = true,
    notify = true,
    transform = true,
    veto = true,
}

local MAX_NAME_BYTES = 64
local MAX_PRIORITY = 128
local MAX_SUBSCRIPTIONS = 256

local function fail(message, level)
    error("event_pipeline: " .. message, level or 3)
end

local function is_integer(value)
    return type(value) == "number" and value % 1 == 0
end

local function is_dotted_name(value)
    return type(value) == "string" and
        #value >= 1 and
        #value <= MAX_NAME_BYTES and
        string.match(value, "^[a-z][a-z0-9_.]*$") ~= nil and
        string.sub(value, -1) ~= "." and
        string.find(value, "..", 1, true) == nil
end

local function is_mod_name(value)
    return type(value) == "string" and
        value ~= "" and
        string.match(value, "^[a-z0-9_]+$") ~= nil
end

local function subscription_precedes(left, right)
    if left.priority ~= right.priority then
        return left.priority > right.priority
    end
    return left.sequence < right.sequence
end

local function create_token(subscription)
    local token = {}

    function token.disable()
        if not subscription.active then
            return false
        end
        subscription.active = false
        return true
    end

    function token.is_active()
        return subscription.active
    end

    return token
end

local function dispatch_notify(snapshot, ...)
    local invoked = 0
    for _, subscription in ipairs(snapshot) do
        if subscription.active then
            subscription.handler(...)
            invoked = invoked + 1
        end
    end
    return invoked
end

local function dispatch_transform(snapshot, value, ...)
    local transformed = value
    for _, subscription in ipairs(snapshot) do
        if subscription.active then
            local replacement = subscription.handler(transformed, ...)
            if replacement == nil then
                fail("transform handler must return a non-nil value", 4)
            end
            transformed = replacement
        end
    end
    return transformed
end

local function dispatch_veto(snapshot, ...)
    for _, subscription in ipairs(snapshot) do
        if subscription.active then
            local accepted = subscription.handler(...)
            if type(accepted) ~= "boolean" then
                fail("veto handler must return a boolean", 4)
            end
            if not accepted then
                return false
            end
        end
    end
    return true
end

local function dispatch_handled(snapshot, ...)
    for _, subscription in ipairs(snapshot) do
        if subscription.active then
            local handled, result = subscription.handler(...)
            if type(handled) ~= "boolean" then
                fail("handled handler must return a boolean", 4)
            end
            if handled then
                return true, result
            end
        end
    end
    return false, nil
end

local event_pipeline = {}

function event_pipeline.create(name, mode)
    if not is_dotted_name(name) then
        fail("name must be a 1 to 64 byte lowercase dotted identifier", 2)
    end
    if not VALID_MODES[mode] then
        fail("mode must be notify, transform, veto, or handled", 2)
    end

    local next_sequence = 0
    local subscriptions = {}
    local pipeline = {}

    local function compact_and_count()
        local active = {}
        for _, subscription in ipairs(subscriptions) do
            if subscription.active then
                active[#active + 1] = subscription
            end
        end
        subscriptions = active
        return #active
    end

    local function snapshot_active()
        compact_and_count()
        local snapshot = {}
        for index, subscription in ipairs(subscriptions) do
            snapshot[index] = subscription
        end
        return snapshot
    end

    function pipeline.subscribe(_, owner, priority, handler)
        if not is_mod_name(owner) then
            fail("owner must be a non-empty lowercase Luanti mod name", 2)
        end
        if not is_integer(priority) or
            priority < -MAX_PRIORITY or priority > MAX_PRIORITY then
            fail("priority must be an integer from -128 through 128", 2)
        end
        if type(handler) ~= "function" then
            fail("handler must be a function", 2)
        end
        if compact_and_count() >= MAX_SUBSCRIPTIONS then
            fail("pipeline already has 256 active subscriptions", 2)
        end

        next_sequence = next_sequence + 1
        local subscription = {
            active = true,
            handler = handler,
            owner = owner,
            priority = priority,
            sequence = next_sequence,
        }
        subscriptions[#subscriptions + 1] = subscription
        table.sort(subscriptions, subscription_precedes)
        return create_token(subscription)
    end

    function pipeline.emit(_, ...)
        local snapshot = snapshot_active()
        if mode == "notify" then
            return dispatch_notify(snapshot, ...)
        end
        if mode == "transform" then
            return dispatch_transform(snapshot, ...)
        end
        if mode == "veto" then
            return dispatch_veto(snapshot, ...)
        end
        return dispatch_handled(snapshot, ...)
    end

    return pipeline
end

return event_pipeline
