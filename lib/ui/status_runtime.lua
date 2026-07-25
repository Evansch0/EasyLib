local DEFAULT_ACTIVE_LIMIT = 4096
local DEFAULT_OWNER_PLAYER_LIMIT = 64
local DEFAULT_SEQUENCE_LIMIT = 4294967295

local CHANGE_FIELDS = {
    "position",
    "offset",
    "alignment",
    "number",
    "size",
    "style",
    "z_index",
    "text",
}

local VECTOR_FIELDS = {
    alignment = true,
    offset = true,
    position = true,
    size = true,
}

local function problem(code, path, expected)
    return {
        code = code,
        expected = expected,
        path = path,
    }
end

local function same_value(field, left, right)
    if not VECTOR_FIELDS[field] then
        return left == right
    end
    return type(left) == "table" and type(right) == "table" and
        rawget(left, "x") == rawget(right, "x") and
        rawget(left, "y") == rawget(right, "y")
end

return function(core, status_definition, player_lifecycle, options)
    options = options or {}

    local active_count = 0
    local active_limit = options.active_limit or DEFAULT_ACTIVE_LIMIT
    local next_sequence = 0
    local owner_player_limit =
        options.owner_player_limit or DEFAULT_OWNER_PLAYER_LIMIT
    local runtime = {}
    local sequence_limit = options.sequence_limit or DEFAULT_SEQUENCE_LIMIT
    local states_by_player_name = {}
    local remove_display
    local set_display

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
        if not checked or is_player ~= true or not named or
            type(player_name) ~= "string" or player_name == "" then
            return nil, problem(
                "argument",
                "player",
                "current connected player ObjectRef"
            )
        end
        local found, current = pcall(core.get_player_by_name, player_name)
        if not found or current ~= player then
            return nil, problem(
                "argument",
                "player",
                "current connected player ObjectRef"
            )
        end
        return player_name
    end

    local function method_for(player, method_name, path)
        local accessed, method = pcall(function()
            return player[method_name]
        end)
        if not accessed or type(method) ~= "function" then
            return nil, problem(
                "hud_update",
                path,
                "supported player HUD method"
            )
        end
        return method
    end

    local function add_hud(player, definition)
        local method, method_problem = method_for(
            player,
            "hud_add",
            "player.hud_add"
        )
        if not method then
            return nil, method_problem
        end
        local called, id = pcall(method, player, definition)
        if not called or type(id) ~= "number" or id % 1 ~= 0 or
            id < 0 or id > 4294967295 then
            return nil, problem(
                "hud_display",
                "player.hud_add",
                "successful text HUD addition"
            )
        end
        return id
    end

    local function get_hud(player, id)
        local method, method_problem = method_for(
            player,
            "hud_get",
            "player.hud_get"
        )
        if not method then
            return nil, nil, method_problem
        end
        local called, definition = pcall(method, player, id)
        if not called then
            return nil, nil, problem(
                "hud_update",
                "player.hud_get",
                "readable owned HUD state"
            )
        end
        if definition ~= nil and type(definition) ~= "table" then
            return nil, nil, problem(
                "hud_update",
                "player.hud_get",
                "HUD definition table or missing element"
            )
        end
        return definition, definition ~= nil
    end

    local function change_hud(player, id, field, value)
        local method, method_problem = method_for(
            player,
            "hud_change",
            "player.hud_change"
        )
        if not method then
            return nil, method_problem
        end
        local called, changed = pcall(method, player, id, field, value)
        if not called or changed ~= true then
            return nil, problem(
                "hud_update",
                "player.hud_change",
                "successful owned HUD update"
            )
        end
        return true
    end

    local function remove_hud(player, id)
        local method, method_problem = method_for(
            player,
            "hud_remove",
            "player.hud_remove"
        )
        if not method then
            return nil, method_problem
        end
        local called, removed = pcall(method, player, id)
        if not called or removed ~= true then
            return nil, problem(
                "hud_update",
                "player.hud_remove",
                "successful owned HUD removal"
            )
        end
        return true
    end

    local function find_display(state, display)
        for index, candidate in ipairs(state.displays) do
            if candidate == display then
                return index
            end
        end
        return nil
    end

    local function release_display(display)
        if not display.active then
            return false
        end
        local state = display.state
        local index = state and find_display(state, display)
        if index then
            table.remove(state.displays, index)
            state.owner_counts[display.status.owner] =
                state.owner_counts[display.status.owner] - 1
            if state.owner_counts[display.status.owner] == 0 then
                state.owner_counts[display.status.owner] = nil
            end
        end
        if display.status.displays_by_player[state.player] == display then
            display.status.displays_by_player[state.player] = nil
        end
        display.active = false
        display.state = nil
        active_count = active_count - 1
        if state and #state.displays == 0 and
            states_by_player_name[state.player_name] == state then
            states_by_player_name[state.player_name] = nil
        end
        return true
    end

    local function invalidate_state(state)
        local displays = state.displays
        for index = #displays, 1, -1 do
            release_display(displays[index])
        end
        if states_by_player_name[state.player_name] == state then
            states_by_player_name[state.player_name] = nil
        end
        state.player = nil
    end

    local function state_for(player_name, player)
        local state = states_by_player_name[player_name]
        if state and state.player ~= player then
            invalidate_state(state)
            state = nil
        end
        if not state then
            state = {
                displays = {},
                owner_counts = {},
                player = player,
                player_name = player_name,
            }
            states_by_player_name[player_name] = state
        end
        return state
    end

    local function reconcile(display, text)
        local target = status_definition.engine(
            display.status.style,
            display.marker,
            text
        )
        local current, present, read_problem = get_hud(
            display.state.player,
            display.id
        )
        if read_problem then
            return nil, read_problem
        end
        if not present or rawget(current, "name") ~= display.marker or
            rawget(current, "type") ~= "text" then
            local id, add_problem = add_hud(display.state.player, target)
            if id == nil then
                return nil, add_problem
            end
            display.id = id
            display.text = text
            return true
        end

        local changed = false
        for _, field in ipairs(CHANGE_FIELDS) do
            local value = rawget(target, field)
            if not same_value(field, rawget(current, field), value) then
                local written, write_problem = change_hud(
                    display.state.player,
                    display.id,
                    field,
                    value
                )
                if not written then
                    return nil, write_problem
                end
                changed = true
            end
        end
        display.text = text
        return changed
    end

    local function current_original_player(display)
        local found, current = pcall(
            core.get_player_by_name,
            display.player_name
        )
        if not found then
            return nil, problem(
                "hud_update",
                "player",
                "readable current player identity"
            )
        end
        if current ~= display.state.player then
            invalidate_state(display.state)
            return false
        end
        return true
    end

    local function create_display(status, state, text, id)
        local display = {
            active = true,
            id = id,
            marker = status.marker,
            player_name = state.player_name,
            state = state,
            status = status,
            text = text,
        }

        function display.is_active()
            return display.active
        end

        function display.remove()
            return remove_display(display)
        end

        function display.set(text_value)
            return set_display(display, text_value)
        end

        return display
    end

    set_display = function(display, text)
        if not display.active then
            return nil, problem(
                "argument",
                "indicator",
                "active status indicator handle"
            )
        end
        local current, current_problem = current_original_player(display)
        if current_problem then
            return nil, current_problem
        end
        if not current then
            return nil, problem(
                "argument",
                "player",
                "original connected player ObjectRef"
            )
        end
        return reconcile(display, text)
    end

    remove_display = function(display)
        if not display.active then
            return false
        end
        local current, current_problem = current_original_player(display)
        if current_problem then
            return nil, current_problem
        end
        if not current then
            return true
        end
        local definition, present, read_problem = get_hud(
            display.state.player,
            display.id
        )
        if read_problem then
            return nil, read_problem
        end
        if present and rawget(definition, "name") == display.marker and
            rawget(definition, "type") == "text" then
            local removed, remove_problem = remove_hud(
                display.state.player,
                display.id
            )
            if not removed then
                return nil, remove_problem
            end
        end
        release_display(display)
        return true
    end

    function runtime.define(owner, style)
        if next_sequence >= sequence_limit then
            return nil, problem(
                "status_limit",
                "statuses",
                "available process-wide status marker sequence"
            )
        end
        next_sequence = next_sequence + 1
        return {
            displays_by_player = {},
            marker = "easier:" .. owner .. ":status:" ..
                tostring(next_sequence),
            owner = owner,
            style = style,
        }
    end

    function runtime.show(status, player, text)
        local player_name, player_problem = live_player(player)
        if not player_name then
            return nil, nil, player_problem
        end
        local state = state_for(player_name, player)
        local existing = status.displays_by_player[player]
        if existing and existing.active then
            local changed, reconcile_problem = reconcile(existing, text)
            if reconcile_problem then
                return nil, nil, reconcile_problem
            end
            return existing, changed
        end
        if active_count >= active_limit then
            return nil, nil, problem(
                "status_limit",
                "indicators",
                string.format(
                    "fewer than %d active status indicators",
                    active_limit
                )
            )
        end
        local owner_count = state.owner_counts[status.owner] or 0
        if owner_count >= owner_player_limit then
            return nil, nil, problem(
                "status_limit",
                "player.indicators",
                string.format(
                    "fewer than %d active owner status indicators for player",
                    owner_player_limit
                )
            )
        end
        local target = status_definition.engine(
            status.style,
            status.marker,
            text
        )
        local id, add_problem = add_hud(player, target)
        if id == nil then
            return nil, nil, add_problem
        end
        local display = create_display(status, state, text, id)
        state.displays[#state.displays + 1] = display
        state.owner_counts[status.owner] = owner_count + 1
        status.displays_by_player[player] = display
        active_count = active_count + 1
        return display, true
    end

    local function leave_player(player, player_name)
        local state = states_by_player_name[player_name]
        if state and state.player == player then
            invalidate_state(state)
        end
    end

    player_lifecycle.subscribe("status_hud", leave_player)
    return runtime
end
