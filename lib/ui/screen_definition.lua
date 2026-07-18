local MAX_EVENT_COUNT = 64
local MAX_ID_BYTES = 64

local ALLOWED_FIELDS = {
    allow_raw = true,
    events = true,
    render = true,
}

return function(diagnostics)
    local screen_definition = {}

    local function raise(code, consumer, path, expected, received)
        diagnostics.raise(code, {
            consumer = consumer,
            operation = "mod.ui.screen",
            path = path,
            expected = expected,
            received = received,
        }, 4)
    end

    local function validate_root(consumer, definition)
        if type(definition) ~= "table" then
            raise(
                "E_ARGUMENT_TYPE",
                consumer,
                "definition",
                "plain table",
                definition
            )
        end
        if getmetatable(definition) ~= nil then
            raise(
                "E_ARGUMENT_VALUE",
                consumer,
                "definition",
                "table without metatable",
                definition
            )
        end

        for key in next, definition do
            if type(key) ~= "string" or not ALLOWED_FIELDS[key] then
                raise(
                    "E_ARGUMENT_VALUE",
                    consumer,
                    "definition[key]",
                    "allow_raw, events, or render",
                    key
                )
            end
        end
    end

    local function copy_allow_raw(consumer, definition)
        local allow_raw = rawget(definition, "allow_raw")
        if allow_raw == nil then
            return false
        end
        if type(allow_raw) ~= "boolean" then
            raise(
                "E_ARGUMENT_TYPE",
                consumer,
                "definition.allow_raw",
                "boolean",
                allow_raw
            )
        end
        return allow_raw
    end

    local function copy_render(consumer, definition)
        local render = rawget(definition, "render")
        if type(render) ~= "function" then
            raise(
                "E_ARGUMENT_TYPE",
                consumer,
                "definition.render",
                "function",
                render
            )
        end
        return render
    end

    local function copy_events(consumer, definition)
        local events = rawget(definition, "events")
        if events == nil then
            return {}, {}
        end
        if type(events) ~= "table" then
            raise(
                "E_ARGUMENT_TYPE",
                consumer,
                "definition.events",
                "plain event map",
                events
            )
        end
        if getmetatable(events) ~= nil then
            raise(
                "E_ARGUMENT_VALUE",
                consumer,
                "definition.events",
                "table without metatable",
                events
            )
        end

        local event_ids = {}
        for event_id in next, events do
            if type(event_id) ~= "string" or #event_id < 1 or
                #event_id > MAX_ID_BYTES or
                not string.match(event_id, "^[a-z][a-z0-9_]*$") then
                raise(
                    "E_ARGUMENT_VALUE",
                    consumer,
                    "definition.events[key]",
                    "1 to 64 byte lowercase identifier",
                    event_id
                )
            end
            event_ids[#event_ids + 1] = event_id
        end
        if #event_ids > MAX_EVENT_COUNT then
            raise(
                "E_ARGUMENT_VALUE",
                consumer,
                "definition.events",
                "at most 64 event handlers",
                events
            )
        end
        table.sort(event_ids)

        local copy = {}
        for _, event_id in ipairs(event_ids) do
            local handler = rawget(events, event_id)
            if type(handler) ~= "function" then
                raise(
                    "E_ARGUMENT_TYPE",
                    consumer,
                    "definition.events." .. event_id,
                    "function",
                    handler
                )
            end
            copy[event_id] = handler
        end
        return copy, event_ids
    end

    function screen_definition.build(consumer, definition)
        validate_root(consumer, definition)
        local events, event_ids = copy_events(consumer, definition)
        return {
            allow_raw = copy_allow_raw(consumer, definition),
            event_ids = event_ids,
            events = events,
            render = copy_render(consumer, definition),
        }
    end

    return screen_definition
end
