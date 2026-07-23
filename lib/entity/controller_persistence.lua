local MAXIMUM_SERIALIZED_BYTES = 4096
local MAXIMUM_STATE_ELAPSED = 3600

local function problem(code, path, expected, received)
    return {
        code = code,
        expected = expected,
        path = path,
        received_type = type(received),
    }
end

local function finite_number(value)
    return type(value) == "number" and
        value == value and
        value ~= math.huge and
        value ~= -math.huge
end

return function(state_codec)
    local controller_persistence = {}

    local function copy_snapshot(snapshot, states, fixed_step)
        if type(snapshot) ~= "table" or getmetatable(snapshot) ~= nil then
            return nil, problem(
                "invalid_snapshot",
                "state",
                "plain exact controller snapshot",
                snapshot
            )
        end

        local field_count = 0
        for key in next, snapshot do
            field_count = field_count + 1
            if key ~= "fixed_accumulator" and key ~= "state" and
                key ~= "state_elapsed" then
                return nil, problem(
                    "invalid_snapshot",
                    "state[key]",
                    "fixed_accumulator, state, or state_elapsed",
                    key
                )
            end
        end
        if field_count ~= 3 then
            return nil, problem(
                "invalid_snapshot",
                "state",
                "exactly three controller fields",
                snapshot
            )
        end

        local state = rawget(snapshot, "state")
        if type(state) ~= "string" or
            type(rawget(states, state)) ~= "function" then
            return nil, problem(
                "invalid_snapshot",
                "state.state",
                "registered controller state name",
                state
            )
        end

        local state_elapsed = rawget(snapshot, "state_elapsed")
        if not finite_number(state_elapsed) or state_elapsed < 0 or
            state_elapsed > MAXIMUM_STATE_ELAPSED then
            return nil, problem(
                "invalid_snapshot",
                "state.state_elapsed",
                "finite number from 0 through 3600",
                state_elapsed
            )
        end

        local fixed_accumulator = rawget(snapshot, "fixed_accumulator")
        local accumulator_valid = finite_number(fixed_accumulator) and
            fixed_accumulator >= 0
        if fixed_step then
            accumulator_valid = accumulator_valid and
                fixed_accumulator < fixed_step.interval
        else
            accumulator_valid = accumulator_valid and fixed_accumulator == 0
        end
        if not accumulator_valid then
            return nil, problem(
                "invalid_snapshot",
                "state.fixed_accumulator",
                fixed_step and
                    "finite number from 0 inclusive to interval exclusive" or
                    "zero for native cadence",
                fixed_accumulator
            )
        end

        return {
            fixed_accumulator = fixed_accumulator,
            state = state,
            state_elapsed = state_elapsed,
        }
    end

    local function serialized_within_limit(serialized)
        if type(serialized) ~= "string" then
            return nil, problem(
                "invalid_argument",
                "serialized",
                "string",
                serialized
            )
        end
        if #serialized > MAXIMUM_SERIALIZED_BYTES then
            return nil, problem(
                "limit_exceeded",
                "serialized",
                "at most 4096 bytes",
                serialized
            )
        end
        return true
    end

    function controller_persistence.create(
        configuration,
        states,
        fixed_step,
        initial_state,
        parse_json,
        write_json
    )
        local codec = state_codec.create({
            migrations = configuration.migrations,
            parse_json = parse_json,
            revision = configuration.revision,
            schema = configuration.schema,
            write_json = write_json,
        })
        local initial_snapshot = {
            fixed_accumulator = 0,
            state = initial_state,
            state_elapsed = 0,
        }
        local adapter = {}

        function adapter.initial_snapshot(_)
            return {
                fixed_accumulator = initial_snapshot.fixed_accumulator,
                state = initial_snapshot.state,
                state_elapsed = initial_snapshot.state_elapsed,
            }
        end

        function adapter.restore(_, serialized)
            local within_limit, limit_problem = serialized_within_limit(
                serialized
            )
            if not within_limit then
                return nil, limit_problem
            end
            local decoded, info = codec:decode(serialized)
            if not decoded then
                return nil, info
            end
            local snapshot, snapshot_problem = copy_snapshot(
                decoded,
                states,
                fixed_step
            )
            if not snapshot then
                return nil, snapshot_problem
            end
            return snapshot, info
        end

        function adapter.serialize(_, snapshot)
            local owned, snapshot_problem = copy_snapshot(
                snapshot,
                states,
                fixed_step
            )
            if not owned then
                return nil, snapshot_problem
            end
            local serialized, encode_problem = codec:encode(owned)
            if not serialized then
                return nil, encode_problem
            end
            local within_limit, limit_problem = serialized_within_limit(
                serialized
            )
            if not within_limit then
                return nil, limit_problem
            end
            return serialized
        end

        local initial_serialized, initial_problem = adapter:serialize(
            initial_snapshot
        )
        if not initial_serialized then
            return nil, initial_problem
        end

        function adapter.initial_serialized(_)
            return initial_serialized
        end

        return adapter
    end

    return controller_persistence
end
