local FORM_PREFIX = "easier:ui:"
local MAX_FIELD_BYTES = 32768
local MAX_FIELD_COUNT = 132
local MAX_SEQUENCE = 4294967295
local REFILL_PER_MICROSECOND = 4 / 1000000
local TOKEN_CAPACITY = 8

local function problem(code, path, expected)
    return {
        code = code,
        expected = expected,
        path = path,
    }
end

local function shallow_copy(source)
    local copy = {}
    for key, value in next, source do
        copy[key] = value
    end
    return copy
end

local function copy_compiled(compiled)
    local schema = {
        actions = shallow_copy(compiled.schema.actions),
        values = {},
    }
    for name, definition in next, compiled.schema.values do
        schema.values[name] = shallow_copy(definition)
    end
    return {
        formspec = compiled.formspec,
        initial_values = shallow_copy(compiled.initial_values),
        schema = schema,
        version = compiled.version,
    }
end

return function(core, session_data, read_only, player_lifecycle, options)
    options = options or {}

    local active_by_player = {}
    local failure_count = 0
    local router = {}
    local screen_sequence = 0
    local sequence_limit = options.sequence_limit or MAX_SEQUENCE
    local session_sequence = 0

    local function sequence_problem()
        return problem(
            "session_limit",
            "sequence",
            "unused process-local 32-bit sequence number"
        )
    end

    local function exact_close(session)
        pcall(core.close_formspec, session.player_name, session.formname)
    end

    local function deactivate(session, close_client)
        if not session.active or
            active_by_player[session.player_name] ~= session then
            return false
        end
        active_by_player[session.player_name] = nil
        session.active = false
        if close_client then
            exact_close(session)
        end
        return true
    end

    local function make_handle(session)
        local source = {
            player_name = session.player_name,
            screen_name = session.screen.name,
        }

        -- @public session.close
        function source.close()
            return deactivate(session, true)
        end

        -- @public session.is_active
        function source.is_active()
            return session.active and
                active_by_player[session.player_name] == session
        end

        return read_only.freeze(source, {
            consumer = session.screen.consumer,
            path = "session",
        })
    end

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

    local function consume_token(session)
        local now = core.get_us_time()
        if now > session.token_time then
            local elapsed = now - session.token_time
            session.tokens = math.min(
                TOKEN_CAPACITY,
                session.tokens + elapsed * REFILL_PER_MICROSECOND
            )
            session.token_time = now
        end
        if session.tokens < 1 then
            return false
        end
        session.tokens = session.tokens - 1
        return true
    end

    local function fields_within_envelope(fields)
        if type(fields) ~= "table" then
            return false
        end
        local bytes = 0
        local count = 0
        for key, value in next, fields do
            if type(key) ~= "string" or type(value) ~= "string" then
                return false
            end
            count = count + 1
            bytes = bytes + #key + #value
            if count > MAX_FIELD_COUNT or bytes > MAX_FIELD_BYTES then
                return false
            end
        end
        return true
    end

    local function parse_fields(session, fields)
        if not fields_within_envelope(fields) then
            return nil
        end

        local action_id
        local enter_field
        local has_enter = false
        local has_quit = false
        local values = shallow_copy(session.values)
        for key, value in next, fields do
            local value_definition = session.compiled.schema.values[key]
            local declared_action = session.compiled.schema.actions[key]
            if value_definition then
                if value_definition.kind == "field" then
                    if #value > value_definition.max_bytes then
                        return nil
                    end
                    values[value_definition.id] = value
                elseif value_definition.kind == "checkbox" then
                    if value ~= "true" and value ~= "false" then
                        return nil
                    end
                    values[value_definition.id] = value == "true"
                else
                    return nil
                end
            elseif declared_action then
                if action_id ~= nil then
                    return nil
                end
                action_id = declared_action
            elseif key == "quit" then
                if value ~= "true" then
                    return nil
                end
                has_quit = true
            elseif key == "try_quit" then
                if value ~= "true" then
                    return nil
                end
            elseif key == "key_enter" then
                if value ~= "true" then
                    return nil
                end
                has_enter = true
            elseif key == "key_enter_field" then
                enter_field = value
            else
                return nil
            end
        end

        if has_enter then
            if not enter_field or
                not session.compiled.schema.values[enter_field] then
                return nil
            end
        elseif enter_field ~= nil then
            return nil
        end

        return {
            action_id = action_id,
            has_quit = has_quit,
            values = values,
        }
    end

    local function log_handler_failure(session, action_id, failure)
        failure_count = failure_count + 1
        local message = string.format(
            "[easier ui handler] consumer=%s screen=%s event=%s " ..
                "failures=%d error_type=%s",
            session.screen.consumer,
            session.screen.name,
            action_id,
            failure_count,
            type(failure)
        )
        pcall(core.log, "error", message)
    end

    local function dispatch_action(session, action_id, values)
        local handler = session.event_handlers[action_id]
        local handler_data, data_problem = session_data.copy(session.data)
        if data_problem or type(handler) ~= "function" then
            deactivate(session, true)
            return
        end
        local event = {
            id = action_id,
            values = shallow_copy(values),
        }
        deactivate(session, true)
        local handled, failure = pcall(
            handler,
            session.handle,
            event,
            handler_data
        )
        if not handled then
            log_handler_failure(session, action_id, failure)
        end
    end

    local function receive_fields(player, formname, fields)
        if type(formname) ~= "string" or
            string.sub(formname, 1, #FORM_PREFIX) ~= FORM_PREFIX then
            return false
        end

        local player_name = safe_player_name(player)
        local session = player_name and active_by_player[player_name] or nil
        if not session or session.formname ~= formname then
            return true
        end
        if not consume_token(session) then
            deactivate(session, true)
            return true
        end

        local parsed = parse_fields(session, fields)
        if not parsed then
            deactivate(session, true)
            return true
        end
        session.values = parsed.values
        if parsed.has_quit then
            deactivate(session, true)
        elseif parsed.action_id then
            dispatch_action(session, parsed.action_id, parsed.values)
        end
        return true
    end

    local function leave_player(_, player_name)
        local session = active_by_player[player_name]
        if session then
            deactivate(session, false)
        end
    end

    function router.claim_screen()
        if screen_sequence >= sequence_limit then
            return nil, sequence_problem()
        end
        screen_sequence = screen_sequence + 1
        return screen_sequence
    end

    function router.show(screen, player_name, compiled, data)
        local data_copy, data_problem = session_data.copy(data)
        if data_problem then
            return nil, data_problem
        end
        if session_sequence >= sequence_limit then
            return nil, sequence_problem()
        end
        session_sequence = session_sequence + 1

        local owned_compiled = copy_compiled(compiled)
        local formname = FORM_PREFIX .. screen.sequence .. ":" .. session_sequence
        local displayed, display_result = pcall(
            core.show_formspec,
            player_name,
            formname,
            owned_compiled.formspec
        )
        if not displayed or display_result ~= true then
            return nil, problem(
                "ui_display",
                "player",
                "successful formspec display"
            )
        end

        local event_handlers = shallow_copy(screen.event_handlers)
        local session = {
            active = false,
            compiled = owned_compiled,
            data = data_copy,
            event_handlers = event_handlers,
            formname = formname,
            player_name = player_name,
            screen = screen,
            token_time = core.get_us_time(),
            tokens = TOKEN_CAPACITY,
            values = shallow_copy(owned_compiled.initial_values),
        }
        session.handle = make_handle(session)

        local previous = active_by_player[player_name]
        if previous then
            previous.active = false
        end
        active_by_player[player_name] = session
        session.active = true
        return session.handle
    end

    core.register_on_player_receive_fields(receive_fields)
    player_lifecycle.subscribe("ui", leave_player)

    return router
end
