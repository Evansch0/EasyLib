local ALLOWED_FIELDS = {
    fixed_step = true,
    initial_acceleration = true,
    initial_state = true,
    initial_velocity = true,
    persistence = true,
    properties = true,
    states = true,
}

local MAXIMUM_STATE_COUNT = 64
local MAXIMUM_STATE_NAME_BYTES = 64
local MINIMUM_FIXED_INTERVAL = 1 / 120
local MAXIMUM_FIXED_INTERVAL = 1
local DEFAULT_MAXIMUM_SUBSTEPS = 4
local MAXIMUM_FIXED_SUBSTEPS = 8
local MAXIMUM_PERSISTENCE_REVISION = 32
local MAXIMUM_PERSISTENCE_SCHEMA_BYTES = 64
local ZERO_VECTOR = { x = 0, y = 0, z = 0 }

return function(diagnostics, definition_copy, motion_vector)
    local entity_definition = {}

    local function raise(code, consumer, path, expected, received)
        diagnostics.raise(code, {
            consumer = consumer,
            operation = "mod.entities.register",
            path = path,
            expected = expected,
            received = received,
        }, 4)
    end

    local function state_name_is_valid(value)
        return type(value) == "string" and
            value ~= "" and
            #value <= MAXIMUM_STATE_NAME_BYTES and
            string.match(value, "^[a-z0-9][a-z0-9_]*$") ~= nil
    end

    local function validate_root(consumer, definition)
        if type(definition) ~= "table" then
            raise(
                "E_ARGUMENT_TYPE",
                consumer,
                "definition",
                "plain exact entity-controller definition",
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
                    "fixed_step, initial_acceleration, initial_state, " ..
                        "initial_velocity, persistence, properties, or states",
                    key
                )
            end
        end
    end

    local function contains_function(value)
        if type(value) == "function" then
            return true
        end
        if type(value) ~= "table" then
            return false
        end
        for key, child in next, value do
            if type(key) == "function" or contains_function(child) then
                return true
            end
        end
        return false
    end

    local function copy_properties(consumer, definition)
        local properties = rawget(definition, "properties")
        local copy, problem = definition_copy.copy_root(properties, 1)
        if problem then
            raise(
                "E_ARGUMENT_VALUE",
                consumer,
                "definition.properties",
                "bounded acyclic plain object-property data",
                problem.received
            )
        end
        if contains_function(copy) then
            raise(
                "E_ARGUMENT_VALUE",
                consumer,
                "definition.properties[value]",
                "function-free object-property data",
                properties
            )
        end
        if rawget(copy, "physical") ~= true then
            raise(
                "E_ARGUMENT_VALUE",
                consumer,
                "definition.properties.physical",
                "true for a physical Lua entity",
                rawget(copy, "physical")
            )
        end
        if rawget(copy, "static_save") ~= nil then
            raise(
                "E_ARGUMENT_VALUE",
                consumer,
                "definition.properties.static_save",
                "omitted because entity controllers own persistence",
                rawget(copy, "static_save")
            )
        end
        return copy
    end

    local function copy_states(consumer, definition)
        local states = rawget(definition, "states")
        if type(states) ~= "table" then
            raise(
                "E_ARGUMENT_TYPE",
                consumer,
                "definition.states",
                "plain state-name map",
                states
            )
        end
        if getmetatable(states) ~= nil then
            raise(
                "E_ARGUMENT_VALUE",
                consumer,
                "definition.states",
                "table without metatable",
                states
            )
        end

        local state_names = {}
        for state_name in next, states do
            if not state_name_is_valid(state_name) then
                raise(
                    "E_ARGUMENT_VALUE",
                    consumer,
                    "definition.states[key]",
                    "1 to 64 byte lowercase state name",
                    state_name
                )
            end
            state_names[#state_names + 1] = state_name
        end
        if #state_names < 1 or #state_names > MAXIMUM_STATE_COUNT then
            raise(
                "E_ARGUMENT_VALUE",
                consumer,
                "definition.states",
                "map of 1 through 64 state handlers",
                states
            )
        end
        table.sort(state_names)

        local copy = {}
        for _, state_name in ipairs(state_names) do
            local handler = rawget(states, state_name)
            if type(handler) ~= "function" then
                raise(
                    "E_ARGUMENT_TYPE",
                    consumer,
                    "definition.states[value]",
                    "state handler function",
                    handler
                )
            end
            copy[state_name] = handler
        end
        return copy, state_names
    end

    local function copy_initial_state(consumer, definition, states)
        local initial_state = rawget(definition, "initial_state")
        if type(initial_state) ~= "string" then
            raise(
                "E_ARGUMENT_TYPE",
                consumer,
                "definition.initial_state",
                "registered state name",
                initial_state
            )
        end
        if not state_name_is_valid(initial_state) or
            rawget(states, initial_state) == nil then
            raise(
                "E_ARGUMENT_VALUE",
                consumer,
                "definition.initial_state",
                "name present in definition.states",
                initial_state
            )
        end
        return initial_state
    end

    local function copy_initial_vector(consumer, definition, field)
        local value = rawget(definition, field)
        if value == nil then
            value = ZERO_VECTOR
        end
        local copy = motion_vector.copy(value)
        if not copy then
            raise(
                "E_ARGUMENT_VALUE",
                consumer,
                "definition." .. field,
                "exact finite vector from -65536 through 65536",
                value
            )
        end
        return copy
    end

    local function finite_number(value)
        return type(value) == "number" and
            value == value and
            value ~= math.huge and
            value ~= -math.huge
    end

    local function copy_fixed_step(consumer, definition)
        local value = rawget(definition, "fixed_step")
        if value == nil then
            return nil
        end
        if type(value) ~= "table" then
            raise(
                "E_ARGUMENT_TYPE",
                consumer,
                "definition.fixed_step",
                "plain fixed-step configuration",
                value
            )
        end
        if getmetatable(value) ~= nil then
            raise(
                "E_ARGUMENT_VALUE",
                consumer,
                "definition.fixed_step",
                "table without metatable",
                value
            )
        end
        for key in next, value do
            if key ~= "interval" and key ~= "max_substeps" then
                raise(
                    "E_ARGUMENT_VALUE",
                    consumer,
                    "definition.fixed_step[key]",
                    "interval or max_substeps",
                    key
                )
            end
        end

        local interval = rawget(value, "interval")
        if type(interval) ~= "number" then
            raise(
                "E_ARGUMENT_TYPE",
                consumer,
                "definition.fixed_step.interval",
                "finite number from 1/120 through 1",
                interval
            )
        end
        if not finite_number(interval) or
            interval < MINIMUM_FIXED_INTERVAL or
            interval > MAXIMUM_FIXED_INTERVAL then
            raise(
                "E_ARGUMENT_VALUE",
                consumer,
                "definition.fixed_step.interval",
                "finite number from 1/120 through 1",
                interval
            )
        end

        local max_substeps = rawget(value, "max_substeps")
        if max_substeps == nil then
            max_substeps = DEFAULT_MAXIMUM_SUBSTEPS
        end
        if type(max_substeps) ~= "number" then
            raise(
                "E_ARGUMENT_TYPE",
                consumer,
                "definition.fixed_step.max_substeps",
                "integer from 1 through 8",
                max_substeps
            )
        end
        if not finite_number(max_substeps) or
            max_substeps ~= math.floor(max_substeps) or
            max_substeps < 1 or max_substeps > MAXIMUM_FIXED_SUBSTEPS then
            raise(
                "E_ARGUMENT_VALUE",
                consumer,
                "definition.fixed_step.max_substeps",
                "integer from 1 through 8",
                max_substeps
            )
        end

        return {
            interval = interval,
            max_substeps = max_substeps,
        }
    end

    local function copy_persistence(consumer, definition)
        local value = rawget(definition, "persistence")
        if value == nil then
            return nil
        end
        if type(value) ~= "table" then
            raise(
                "E_ARGUMENT_TYPE",
                consumer,
                "definition.persistence",
                "plain persistence configuration",
                value
            )
        end
        if getmetatable(value) ~= nil then
            raise(
                "E_ARGUMENT_VALUE",
                consumer,
                "definition.persistence",
                "table without metatable",
                value
            )
        end
        for key in next, value do
            if key ~= "migrations" and key ~= "revision" and key ~= "schema" then
                raise(
                    "E_ARGUMENT_VALUE",
                    consumer,
                    "definition.persistence[key]",
                    "migrations, revision, or schema",
                    key
                )
            end
        end

        local schema = rawget(value, "schema")
        if type(schema) ~= "string" then
            raise(
                "E_ARGUMENT_TYPE",
                consumer,
                "definition.persistence.schema",
                "1 to 64 byte lowercase identifier",
                schema
            )
        end
        if schema == "" or #schema > MAXIMUM_PERSISTENCE_SCHEMA_BYTES or
            string.match(schema, "^[a-z][a-z0-9_.:-]*$") == nil then
            raise(
                "E_ARGUMENT_VALUE",
                consumer,
                "definition.persistence.schema",
                "1 to 64 byte lowercase identifier",
                schema
            )
        end

        local revision = rawget(value, "revision")
        if type(revision) ~= "number" then
            raise(
                "E_ARGUMENT_TYPE",
                consumer,
                "definition.persistence.revision",
                "integer from 1 through 32",
                revision
            )
        end
        if not finite_number(revision) or revision ~= math.floor(revision) or
            revision < 1 or revision > MAXIMUM_PERSISTENCE_REVISION then
            raise(
                "E_ARGUMENT_VALUE",
                consumer,
                "definition.persistence.revision",
                "integer from 1 through 32",
                revision
            )
        end

        local supplied_migrations = rawget(value, "migrations")
        if supplied_migrations == nil then
            supplied_migrations = {}
        end
        if type(supplied_migrations) ~= "table" then
            raise(
                "E_ARGUMENT_TYPE",
                consumer,
                "definition.persistence.migrations",
                "plain complete prior-revision map",
                supplied_migrations
            )
        end
        if getmetatable(supplied_migrations) ~= nil then
            raise(
                "E_ARGUMENT_VALUE",
                consumer,
                "definition.persistence.migrations",
                "table without metatable",
                supplied_migrations
            )
        end

        local migrations = {}
        for source_revision, migration in next, supplied_migrations do
            if type(source_revision) ~= "number" or
                source_revision ~= math.floor(source_revision) or
                source_revision < 1 or source_revision >= revision or
                type(migration) ~= "function" then
                raise(
                    "E_ARGUMENT_VALUE",
                    consumer,
                    "definition.persistence.migrations[key]",
                    "one function for every integer revision before current",
                    source_revision
                )
            end
            migrations[source_revision] = migration
        end
        for source_revision = 1, revision - 1 do
            if migrations[source_revision] == nil then
                raise(
                    "E_ARGUMENT_VALUE",
                    consumer,
                    "definition.persistence.migrations[" ..
                        source_revision .. "]",
                    "migration function",
                    nil
                )
            end
        end

        return {
            migrations = migrations,
            revision = revision,
            schema = schema,
        }
    end

    function entity_definition.build(consumer, definition)
        validate_root(consumer, definition)
        local properties = copy_properties(consumer, definition)
        local states, state_names = copy_states(consumer, definition)
        local initial_state = copy_initial_state(consumer, definition, states)

        return {
            fixed_step = copy_fixed_step(consumer, definition),
            initial_acceleration = copy_initial_vector(
                consumer,
                definition,
                "initial_acceleration"
            ),
            initial_state = initial_state,
            initial_velocity = copy_initial_vector(
                consumer,
                definition,
                "initial_velocity"
            ),
            persistence = copy_persistence(consumer, definition),
            properties = properties,
            state_names = state_names,
            states = states,
        }
    end

    return entity_definition
end
