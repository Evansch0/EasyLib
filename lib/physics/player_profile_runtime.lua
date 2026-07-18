local DEFAULT_SEQUENCE_LIMIT = 4294967295
local DEFAULT_TOKEN_LIMIT = 128
local MAX_OVERRIDE = 65536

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

return function(core, profile_definition, player_lifecycle, options)
    options = options or {}

    local boolean_fields = profile_definition.boolean_fields
    local numeric_fields = profile_definition.numeric_fields
    local next_sequence = 0
    local runtime = {}
    local sequence_limit = options.sequence_limit or DEFAULT_SEQUENCE_LIMIT
    local states_by_player = {}
    local token_limit = options.token_limit or DEFAULT_TOKEN_LIMIT
    local remove_token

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

    local function copy_override(player)
        local accessed, getter = pcall(function()
            return player.get_physics_override
        end)
        if not accessed or type(getter) ~= "function" then
            return nil, problem(
                "physics_update",
                "player.physics",
                "readable complete physics override"
            )
        end
        local read, source = pcall(getter, player)
        if not read or type(source) ~= "table" then
            return nil, problem(
                "physics_update",
                "player.physics",
                "readable complete physics override"
            )
        end
        local result = {}
        for _, field in ipairs(numeric_fields) do
            local value = rawget(source, field)
            local minimum = field == "liquid_fluidity" and 1 or 0
            if not finite_number(value) or value < minimum or
                value > MAX_OVERRIDE then
                return nil, problem(
                    "physics_update",
                    "player.physics." .. field,
                    "supported finite current override"
                )
            end
            result[field] = value
        end
        for _, field in ipairs(boolean_fields) do
            local value = rawget(source, field)
            if type(value) ~= "boolean" then
                return nil, problem(
                    "physics_update",
                    "player.physics." .. field,
                    "current boolean override"
                )
            end
            result[field] = value
        end
        return result
    end

    local function same_override(left, right)
        for _, field in ipairs(numeric_fields) do
            if left[field] ~= right[field] then
                return false
            end
        end
        for _, field in ipairs(boolean_fields) do
            if left[field] ~= right[field] then
                return false
            end
        end
        return true
    end

    local function resolved_override(state)
        local resolved = {}
        for _, field in ipairs(numeric_fields) do
            local value = state.baseline[field]
            for _, token in ipairs(state.tokens) do
                local factor = rawget(token.profile, field)
                if factor ~= nil then
                    value = math.min(MAX_OVERRIDE, value * factor)
                end
            end
            resolved[field] = value
        end
        for _, field in ipairs(boolean_fields) do
            local value = state.baseline[field]
            local winning_priority
            local winning_sequence
            for _, token in ipairs(state.tokens) do
                local candidate = rawget(token.profile, field)
                if candidate ~= nil then
                    local priority = token.profile.priority
                    if winning_priority == nil or priority > winning_priority or
                        (priority == winning_priority and
                            token.sequence > winning_sequence) then
                        value = candidate
                        winning_priority = priority
                        winning_sequence = token.sequence
                    end
                end
            end
            resolved[field] = value
        end
        return resolved
    end

    local function set_override(player, target)
        local accessed, setter = pcall(function()
            return player.set_physics_override
        end)
        if not accessed or type(setter) ~= "function" then
            return nil, problem(
                "physics_update",
                "player.physics",
                "successful physics override update"
            )
        end
        local written = pcall(setter, player, target)
        if not written then
            return nil, problem(
                "physics_update",
                "player.physics",
                "successful physics override update"
            )
        end
        return true
    end

    local function invalidate_state(state)
        if states_by_player[state.player_name] == state then
            states_by_player[state.player_name] = nil
        end
        for _, token in ipairs(state.tokens) do
            token.active = false
        end
        state.tokens = {}
        state.player = nil
    end

    local function make_token(state, profile, sequence)
        local token = {
            active = true,
            profile = profile,
            sequence = sequence,
            state = state,
        }

        function token.is_active()
            return token.active and
                states_by_player[state.player_name] == state
        end

        function token.remove()
            return remove_token(token)
        end

        return token
    end

    local function find_token(state, target)
        for index, token in ipairs(state.tokens) do
            if token == target then
                return index
            end
        end
        return nil
    end

    remove_token = function(token)
        if not token.is_active() then
            return false
        end
        local state = token.state
        local found, current = pcall(
            core.get_player_by_name,
            state.player_name
        )
        if found and current ~= state.player then
            invalidate_state(state)
            return false
        end
        if not found then
            return nil, problem(
                "physics_update",
                "player",
                "readable current player identity"
            )
        end

        local actual, read_problem = copy_override(state.player)
        if not actual then
            return nil, read_problem
        end
        local index = find_token(state, token)
        if not index then
            invalidate_state(state)
            return false
        end
        table.remove(state.tokens, index)
        local target = #state.tokens == 0 and state.baseline or
            resolved_override(state)
        if not same_override(actual, target) then
            local written, write_problem = set_override(state.player, target)
            if not written then
                table.insert(state.tokens, index, token)
                return nil, write_problem
            end
        end
        token.active = false
        if #state.tokens == 0 then
            states_by_player[state.player_name] = nil
            state.player = nil
        end
        return true
    end

    local function leave_player(player, player_name)
        local state = states_by_player[player_name]
        if state and state.player == player then
            invalidate_state(state)
        end
    end

    function runtime.apply(profile, player)
        local player_name, player_problem = live_player(player)
        if not player_name then
            return nil, player_problem
        end
        local state = states_by_player[player_name]
        if state and state.player ~= player then
            invalidate_state(state)
            state = nil
        end
        if next_sequence >= sequence_limit then
            return nil, problem(
                "physics_limit",
                "sequence",
                "unused process-local physics token sequence"
            )
        end
        if state and #state.tokens >= token_limit then
            return nil, problem(
                "physics_limit",
                "player",
                "available active physics token capacity"
            )
        end

        local actual, read_problem = copy_override(player)
        if not actual then
            return nil, read_problem
        end
        local created_state = false
        if not state then
            state = {
                baseline = actual,
                player = player,
                player_name = player_name,
                tokens = {},
            }
            states_by_player[player_name] = state
            created_state = true
        end

        next_sequence = next_sequence + 1
        local token = make_token(state, profile, next_sequence)
        state.tokens[#state.tokens + 1] = token
        local target = resolved_override(state)
        if not same_override(actual, target) then
            local written, write_problem = set_override(player, target)
            if not written then
                table.remove(state.tokens)
                token.active = false
                if created_state then
                    states_by_player[player_name] = nil
                end
                return nil, write_problem
            end
        end
        return token
    end

    player_lifecycle.subscribe("physics", leave_player)
    return runtime
end
