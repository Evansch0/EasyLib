local DEFAULT_PLAYER_LIMIT = 256
local DEFAULT_SEQUENCE_LIMIT = 4294967295
local DEFAULT_VOLUME_LIMIT = 64
local SAMPLE_INTERVAL = 0.25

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

return function(
    core,
    player_lifecycle,
    globalstep_dispatcher,
    profile_runtime,
    options
)
    options = options or {}

    local active_count = 0
    local accumulator = 0
    local next_player_sequence = 0
    local next_volume_sequence = 0
    local player_limit = bounded_option(
        options,
        "player_limit",
        DEFAULT_PLAYER_LIMIT,
        DEFAULT_PLAYER_LIMIT
    )
    local sequence_limit = bounded_option(
        options,
        "sequence_limit",
        DEFAULT_SEQUENCE_LIMIT,
        DEFAULT_SEQUENCE_LIMIT
    )
    local volume_limit = bounded_option(
        options,
        "volume_limit",
        DEFAULT_VOLUME_LIMIT,
        DEFAULT_VOLUME_LIMIT
    )
    local players = {}
    local players_by_name = {}
    local remove_volume
    local runtime = {}
    local started = false
    local tracker_reports = {}
    local volumes = {}

    local function report_once(holder, consumer, stage, category, sequence)
        local key = stage .. ":" .. category
        if holder[key] then
            return
        end
        holder[key] = true
        local message = string.format(
            "[easier E_PLAYER_VOLUME_RUNTIME] " ..
                "consumer=%s stage=%s category=%s sequence=%d",
            consumer,
            stage,
            category,
            sequence
        )
        pcall(core.log, "error", message)
    end

    local function remove_player_state(state)
        if not state.active then
            return
        end
        if players_by_name[state.player_name] == state then
            players_by_name[state.player_name] = nil
        end
        for index, candidate in ipairs(players) do
            if candidate == state then
                table.remove(players, index)
                break
            end
        end
        state.active = false
        state.player = nil
    end

    local function clear_membership(volume, state, stage)
        local token = volume.memberships[state]
        if not token then
            return true
        end
        local called, removed, runtime_problem = pcall(token.remove)
        if not called or runtime_problem then
            local category = runtime_problem and runtime_problem.code or
                "unexpected_failure"
            if category ~= "argument" and category ~= "physics_limit" and
                category ~= "physics_update" then
                category = "unexpected_failure"
            end
            report_once(
                volume.reports,
                volume.owner,
                stage,
                category,
                volume.sequence
            )
            return nil, runtime_problem or problem(
                "volume_update",
                "player.physics",
                "successful volume profile removal"
            )
        end
        volume.memberships[state] = nil
        return removed or removed == false
    end

    local function clear_player_memberships(state, stage)
        local complete = true
        local first_problem
        local snapshot = {}
        for index, volume in ipairs(volumes) do
            snapshot[index] = volume
        end
        for _, volume in ipairs(snapshot) do
            if volume.active and volume.memberships[state] then
                local cleared, runtime_problem =
                    clear_membership(volume, state, stage)
                if not cleared then
                    complete = false
                    first_problem = first_problem or runtime_problem
                end
            end
        end
        return complete, first_problem
    end

    local function forget_all_players()
        local snapshot = {}
        for index, state in ipairs(players) do
            snapshot[index] = state
        end
        for _, state in ipairs(snapshot) do
            remove_player_state(state)
        end
    end

    local function current_player(player)
        local player_type = type(player)
        if player_type ~= "table" and player_type ~= "userdata" then
            return nil
        end
        local accessed, is_player_method, name_method = pcall(function()
            return player.is_player, player.get_player_name
        end)
        if not accessed or type(is_player_method) ~= "function" or
            type(name_method) ~= "function" then
            return nil
        end
        local checked, is_player = pcall(is_player_method, player)
        local named, player_name = pcall(name_method, player)
        if not checked or is_player ~= true or not named or
            type(player_name) ~= "string" or player_name == "" then
            return nil
        end
        local found, current = pcall(core.get_player_by_name, player_name)
        if not found or current ~= player then
            return nil
        end
        return player_name
    end

    local function join_player(player)
        if active_count == 0 then
            return
        end
        local player_name = current_player(player)
        if not player_name then
            report_once(
                tracker_reports,
                "player_volumes",
                "join",
                "invalid_player",
                next_player_sequence
            )
            return
        end
        local existing = players_by_name[player_name]
        if existing and existing.player == player then
            return
        end
        if existing then
            clear_player_memberships(existing, "replacement")
            remove_player_state(existing)
        end
        if #players >= player_limit or
            next_player_sequence >= sequence_limit then
            report_once(
                tracker_reports,
                "player_volumes",
                "join",
                "capacity",
                next_player_sequence
            )
            return
        end
        next_player_sequence = next_player_sequence + 1
        local state = {
            active = true,
            player = player,
            player_name = player_name,
            sequence = next_player_sequence,
        }
        players[#players + 1] = state
        players_by_name[player_name] = state
    end

    local function read_position(player)
        local accessed, method = pcall(function()
            return player.get_pos
        end)
        if not accessed or type(method) ~= "function" then
            return nil
        end
        local called, source = pcall(method, player)
        if not called or type(source) ~= "table" then
            return nil
        end
        local x = rawget(source, "x")
        local y = rawget(source, "y")
        local z = rawget(source, "z")
        if not finite_number(x) or not finite_number(y) or
            not finite_number(z) then
            return nil
        end
        return { x = x, y = y, z = z }
    end

    local function contains(volume, position)
        local minimum = volume.definition.min
        local maximum = volume.definition.max
        return position.x >= minimum.x and position.x <= maximum.x and
            position.y >= minimum.y and position.y <= maximum.y and
            position.z >= minimum.z and position.z <= maximum.z
    end

    local function enter_volume(volume, state)
        local called, token, runtime_problem = pcall(
            profile_runtime.apply,
            volume.definition.profile,
            state.player
        )
        if called and token then
            volume.memberships[state] = token
            return true
        end
        local category = runtime_problem and runtime_problem.code or
            "unexpected_failure"
        if category ~= "argument" and category ~= "physics_limit" and
            category ~= "physics_update" then
            category = "unexpected_failure"
        end
        report_once(
            volume.reports,
            volume.owner,
            "apply",
            category,
            volume.sequence
        )
        return false
    end

    local function scan_state(state, volume_snapshot)
        local found, current = pcall(
            core.get_player_by_name,
            state.player_name
        )
        if not found then
            report_once(
                tracker_reports,
                "player_volumes",
                "identity",
                "lookup_failure",
                state.sequence
            )
            clear_player_memberships(state, "identity")
            return
        end
        if current ~= state.player then
            clear_player_memberships(state, "stale_player")
            remove_player_state(state)
            return
        end

        local position = read_position(state.player)
        if not position then
            report_once(
                tracker_reports,
                "player_volumes",
                "position",
                "invalid_position",
                state.sequence
            )
            clear_player_memberships(state, "position")
            return
        end

        for _, volume in ipairs(volume_snapshot) do
            if volume.active and state.active then
                local inside = contains(volume, position)
                local member = volume.memberships[state] ~= nil
                if inside and not member then
                    enter_volume(volume, state)
                elseif not inside and member then
                    clear_membership(volume, state, "exit")
                end
            end
        end
    end

    local function run_globalstep(dtime)
        if active_count == 0 then
            accumulator = 0
            return
        end
        if not finite_number(dtime) or dtime < 0 then
            report_once(
                tracker_reports,
                "player_volumes",
                "step",
                "invalid_time",
                0
            )
            return
        end
        if dtime < SAMPLE_INTERVAL then
            accumulator = accumulator + dtime
            if accumulator < SAMPLE_INTERVAL then
                return
            end
        else
            accumulator = accumulator + (dtime % SAMPLE_INTERVAL)
        end
        accumulator = accumulator % SAMPLE_INTERVAL

        local player_snapshot = {}
        for index, state in ipairs(players) do
            player_snapshot[index] = state
        end
        local volume_snapshot = {}
        for index, volume in ipairs(volumes) do
            volume_snapshot[index] = volume
        end
        for _, state in ipairs(player_snapshot) do
            if state.active then
                scan_state(state, volume_snapshot)
            end
        end
    end

    local function start()
        if started then
            return true
        end
        if type(core.register_on_joinplayer) ~= "function" then
            return nil, problem(
                "unsupported",
                "core.register_on_joinplayer",
                "load-time player join registration"
            )
        end
        local step_token, subscribe_problem =
            globalstep_dispatcher.subscribe(
                "player_volumes",
                run_globalstep
            )
        if not step_token then
            return nil, subscribe_problem
        end
        local registered = pcall(core.register_on_joinplayer, join_player)
        if not registered then
            step_token.disable()
            return nil, problem(
                "engine_registration",
                "core.register_on_joinplayer",
                "successful player join registration"
            )
        end
        started = true
        return true
    end

    remove_volume = function(volume)
        if not volume.active then
            return false
        end
        local complete = true
        local first_problem
        local player_snapshot = {}
        for index, state in ipairs(players) do
            player_snapshot[index] = state
        end
        for _, state in ipairs(player_snapshot) do
            if volume.memberships[state] then
                local cleared, runtime_problem =
                    clear_membership(volume, state, "remove")
                if not cleared then
                    complete = false
                    first_problem = first_problem or runtime_problem
                end
            end
        end
        if not complete then
            return nil, first_problem or problem(
                "volume_update",
                "player.physics",
                "successful volume profile removal"
            )
        end
        volume.active = false
        for index, candidate in ipairs(volumes) do
            if candidate == volume then
                table.remove(volumes, index)
                break
            end
        end
        active_count = active_count - 1
        if active_count == 0 then
            accumulator = 0
            forget_all_players()
        end
        return true
    end

    function runtime.register(owner, definition)
        if active_count >= volume_limit then
            return nil, problem(
                "physics_limit",
                "volumes",
                "available active player-volume capacity"
            )
        end
        if next_volume_sequence >= sequence_limit then
            return nil, problem(
                "physics_limit",
                "sequence",
                "unused process-local player-volume sequence"
            )
        end
        local ready, start_problem = start()
        if not ready then
            return nil, start_problem
        end
        next_volume_sequence = next_volume_sequence + 1
        local volume = {
            active = true,
            definition = definition,
            memberships = {},
            owner = owner,
            reports = {},
            sequence = next_volume_sequence,
        }
        function volume.is_active()
            return volume.active
        end
        function volume.remove()
            return remove_volume(volume)
        end
        volumes[#volumes + 1] = volume
        active_count = active_count + 1
        return volume
    end

    local function leave_player(player, player_name)
        local state = players_by_name[player_name]
        if not state or state.player ~= player then
            return
        end
        for _, volume in ipairs(volumes) do
            volume.memberships[state] = nil
        end
        remove_player_state(state)
    end

    player_lifecycle.subscribe("player_volumes", leave_player)
    return runtime
end
