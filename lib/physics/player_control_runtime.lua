local BOOLEAN_FIELDS = {
    "up",
    "down",
    "left",
    "right",
    "jump",
    "aux1",
    "sneak",
    "dig",
    "place",
    "zoom",
}

local DEFAULT_ACTIVE_LIMIT = 1024
local DEFAULT_PER_PLAYER_LIMIT = 8
local DEFAULT_SEQUENCE_LIMIT = 4294967295
local MAXIMUM_DROPPED_TIME = 3600
local MAXIMUM_IMPULSE = 64
local MAXIMUM_STEP_TIME = 0.25

local function problem(code, path, expected)
    return {
        code = code,
        expected = expected,
        path = path,
    }
end

local function finite_number(value)
    return type(value) == "number" and value == value and
        value ~= math.huge and value ~= -math.huge
end

local function bounded_option(options, field, default, maximum)
    local value = options[field]
    if value == nil then
        return default
    end
    if not finite_number(value) or value ~= math.floor(value) or
        value < 1 or value > maximum then
        error(field .. " must be an integer within its internal bound", 3)
    end
    return value
end

local function copy_booleans(source)
    local copy = {}
    for _, field in ipairs(BOOLEAN_FIELDS) do
        copy[field] = source[field]
    end
    return copy
end

local function empty_booleans()
    local result = {}
    for _, field in ipairs(BOOLEAN_FIELDS) do
        result[field] = false
    end
    return result
end

return function(core, player_lifecycle, options)
    options = options or {}
    local active_limit = bounded_option(
        options,
        "active_limit",
        DEFAULT_ACTIVE_LIMIT,
        DEFAULT_ACTIVE_LIMIT
    )
    local per_player_limit = bounded_option(
        options,
        "per_player_limit",
        DEFAULT_PER_PLAYER_LIMIT,
        DEFAULT_PER_PLAYER_LIMIT
    )
    local sequence_limit = bounded_option(
        options,
        "sequence_limit",
        DEFAULT_SEQUENCE_LIMIT,
        DEFAULT_SEQUENCE_LIMIT
    )
    if active_limit < per_player_limit then
        error("active_limit must cover per_player_limit", 2)
    end

    local active_count = 0
    local next_sequence = 0
    local remove_token
    local run_globalstep
    local runtime = {}
    local started = false
    local states = {}
    local states_by_player = {}

    local function live_player(player)
        local player_type = type(player)
        if player_type ~= "table" and player_type ~= "userdata" then
            return nil, problem(
                "argument",
                "player",
                "current connected player ObjectRef"
            )
        end
        local accessed, is_player_method, name_method = pcall(function()
            return player.is_player, player.get_player_name
        end)
        if not accessed or type(is_player_method) ~= "function" or
            type(name_method) ~= "function" then
            return nil, problem(
                "argument",
                "player",
                "current connected player ObjectRef"
            )
        end
        local checked, is_player = pcall(is_player_method, player)
        local named, player_name = pcall(name_method, player)
        local found, current = pcall(core.get_player_by_name, player_name)
        if not checked or is_player ~= true or not named or
            type(player_name) ~= "string" or player_name == "" or
            not found or current ~= player then
            return nil, problem(
                "argument",
                "player",
                "current connected player ObjectRef"
            )
        end
        return player_name
    end

    local function read_sample(player)
        local accessed, method = pcall(function()
            return player.get_player_control
        end)
        if not accessed or type(method) ~= "function" then
            return nil
        end
        local called, source = pcall(method, player)
        if not called or type(source) ~= "table" or
            getmetatable(source) ~= nil then
            return nil
        end
        local held = {}
        for _, field in ipairs(BOOLEAN_FIELDS) do
            local value = rawget(source, field)
            if type(value) ~= "boolean" then
                return nil
            end
            held[field] = value
        end
        local movement_x = rawget(source, "movement_x")
        local movement_y = rawget(source, "movement_y")
        if not finite_number(movement_x) or movement_x < -1 or
            movement_x > 1 or not finite_number(movement_y) or
            movement_y < -1 or movement_y > 1 then
            return nil
        end
        return {
            held = held,
            movement = { x = movement_x, y = movement_y },
        }
    end

    local function remove_state(state)
        if states_by_player[state.player_name] == state then
            states_by_player[state.player_name] = nil
        end
        for index, candidate in ipairs(states) do
            if candidate == state then
                table.remove(states, index)
                break
            end
        end
        state.active = false
        state.player = nil
        state.previous_held = nil
    end

    local function report_once(token, stage, category)
        if token.reported then
            return
        end
        token.reported = true
        local message = string.format(
            "[easier E_PLAYER_CONTROL_RUNTIME] " ..
                "consumer=%s stage=%s category=%s sequence=%d",
            token.owner,
            stage,
            category,
            token.sequence
        )
        pcall(core.log, "error", message)
    end

    local function invalidate_state(state, stage, category, should_report)
        local snapshot = {}
        for index, token in ipairs(state.controls) do
            snapshot[index] = token
        end
        state.controls = {}
        for _, token in ipairs(snapshot) do
            if token.active then
                if should_report then
                    report_once(token, stage, category)
                end
                token.active = false
                active_count = active_count - 1
            end
        end
        remove_state(state)
    end

    remove_token = function(token)
        local state = token.state
        if not token.active or not state.active then
            return false
        end
        for index, candidate in ipairs(state.controls) do
            if candidate == token then
                table.remove(state.controls, index)
                token.active = false
                active_count = active_count - 1
                if #state.controls == 0 then
                    remove_state(state)
                end
                return true
            end
        end
        token.active = false
        return false
    end

    local function disable_token(token, stage, category)
        if not token.active then
            return
        end
        report_once(token, stage, category)
        remove_token(token)
    end

    local function edge_maps(previous, current)
        local pressed = empty_booleans()
        local released = empty_booleans()
        for _, field in ipairs(BOOLEAN_FIELDS) do
            pressed[field] = current[field] and not previous[field]
            released[field] = previous[field] and not current[field]
        end
        return pressed, released
    end

    local function make_frame(
        sample,
        pressed,
        released,
        effective_time,
        dropped_time
    )
        return {
            dtime = effective_time,
            dropped_time = dropped_time,
            held = copy_booleans(sample.held),
            movement = {
                x = sample.movement.x,
                y = sample.movement.y,
            },
            pressed = copy_booleans(pressed),
            released = copy_booleans(released),
        }
    end

    local function copy_impulse(command)
        if command == nil then
            return nil, true
        end
        if type(command) ~= "table" or getmetatable(command) ~= nil then
            return nil, false
        end
        local count = 0
        for key in next, command do
            count = count + 1
            if key ~= "impulse" then
                return nil, false
            end
        end
        if count ~= 1 then
            return nil, false
        end
        local source = rawget(command, "impulse")
        if type(source) ~= "table" or getmetatable(source) ~= nil then
            return nil, false
        end
        local field_count = 0
        for key in next, source do
            field_count = field_count + 1
            if key ~= "x" and key ~= "y" and key ~= "z" then
                return nil, false
            end
        end
        if field_count ~= 3 then
            return nil, false
        end
        local impulse = {}
        for _, field in ipairs({ "x", "y", "z" }) do
            local value = rawget(source, field)
            if not finite_number(value) or value < -MAXIMUM_IMPULSE or
                value > MAXIMUM_IMPULSE then
                return nil, false
            end
            impulse[field] = value
        end
        return impulse, true
    end

    local function current_identity(state)
        local found, current = pcall(
            core.get_player_by_name,
            state.player_name
        )
        if not found then
            return nil
        end
        return current == state.player
    end

    local function write_impulse(state, impulse)
        local accessed, method = pcall(function()
            return state.player.add_velocity
        end)
        if not accessed or type(method) ~= "function" then
            return false
        end
        return pcall(method, state.player, impulse)
    end

    local function dispatch_state(state, effective_time, dropped_time)
        local identity = current_identity(state)
        if identity == false then
            invalidate_state(state, "sample", "stale_player", false)
            return
        end
        if identity == nil then
            invalidate_state(state, "sample", "identity_failure", true)
            return
        end
        local sample = read_sample(state.player)
        if not sample then
            invalidate_state(state, "sample", "invalid_control", true)
            return
        end
        local pressed, released = edge_maps(
            state.previous_held,
            sample.held
        )
        state.previous_held = copy_booleans(sample.held)

        local snapshot = {}
        for index, token in ipairs(state.controls) do
            snapshot[index] = token
        end
        local aggregate = { x = 0, y = 0, z = 0 }
        for _, token in ipairs(snapshot) do
            if token.active and state.active then
                local called, command = pcall(
                    token.definition.step,
                    make_frame(
                        sample,
                        pressed,
                        released,
                        effective_time,
                        dropped_time
                    )
                )
                if not called then
                    disable_token(token, "handler", "handler_failure")
                else
                    local impulse, valid = copy_impulse(command)
                    if not valid then
                        disable_token(token, "command", "invalid_command")
                    elseif impulse and token.active then
                        aggregate.x = aggregate.x + impulse.x
                        aggregate.y = aggregate.y + impulse.y
                        aggregate.z = aggregate.z + impulse.z
                    end
                end
            end
        end

        if not state.active or
            (aggregate.x == 0 and aggregate.y == 0 and aggregate.z == 0) then
            return
        end
        identity = current_identity(state)
        if identity == false then
            invalidate_state(state, "impulse", "stale_player", false)
            return
        end
        if identity == nil or not write_impulse(state, aggregate) then
            invalidate_state(state, "impulse", "write_failure", true)
        end
    end

    run_globalstep = function(dtime)
        if not finite_number(dtime) or dtime < 0 then
            local invalid_states = {}
            for index, state in ipairs(states) do
                invalid_states[index] = state
            end
            for _, state in ipairs(invalid_states) do
                if state.active then
                    invalidate_state(state, "step", "invalid_time", true)
                end
            end
            return
        end
        local effective_time = math.min(dtime, MAXIMUM_STEP_TIME)
        local dropped_time = math.min(
            MAXIMUM_DROPPED_TIME,
            dtime - effective_time
        )
        local snapshot = {}
        for index, state in ipairs(states) do
            snapshot[index] = state
        end
        for _, state in ipairs(snapshot) do
            if state.active then
                dispatch_state(state, effective_time, dropped_time)
            end
        end
    end

    function runtime.start()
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
                "successful shared player-control callback registration"
            )
        end
        started = true
        return true
    end

    function runtime.attach(owner, definition, player)
        if not started then
            return nil, problem(
                "control_update",
                "runtime",
                "installed player-control runtime"
            )
        end
        local player_name, player_problem = live_player(player)
        if not player_name then
            return nil, player_problem
        end
        local state = states_by_player[player_name]
        if state and state.player ~= player then
            invalidate_state(state, "attach", "stale_player", false)
            state = nil
        end
        if state then
            for _, token in ipairs(state.controls) do
                if token.definition == definition then
                    return nil, problem(
                        "control_duplicate",
                        "player",
                        "one attachment per controller and player"
                    )
                end
            end
        end
        if active_count >= active_limit or
            (state and #state.controls >= per_player_limit) then
            return nil, problem(
                "physics_limit",
                "player",
                "available active player-control capacity"
            )
        end
        if next_sequence >= sequence_limit then
            return nil, problem(
                "physics_limit",
                "sequence",
                "unused process-local control sequence"
            )
        end
        local baseline = read_sample(player)
        if not baseline then
            return nil, problem(
                "control_update",
                "player.controls",
                "readable bounded player controls"
            )
        end
        if not state then
            state = {
                active = true,
                controls = {},
                player = player,
                player_name = player_name,
                previous_held = copy_booleans(baseline.held),
            }
            states[#states + 1] = state
            states_by_player[player_name] = state
        end
        next_sequence = next_sequence + 1
        local token = {
            active = true,
            definition = definition,
            owner = owner,
            reported = false,
            sequence = next_sequence,
            state = state,
        }
        function token.is_active()
            return token.active and state.active
        end
        function token.remove()
            return remove_token(token)
        end
        state.controls[#state.controls + 1] = token
        active_count = active_count + 1
        return token
    end

    local function leave_player(player, player_name)
        local state = states_by_player[player_name]
        if state and state.player == player then
            invalidate_state(state, "leave", "player_leave", false)
        end
    end

    player_lifecycle.subscribe("player_controls", leave_player)
    return runtime
end
