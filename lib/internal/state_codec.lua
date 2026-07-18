local MAX_REVISION = 32
local MAX_SCHEMA_BYTES = 64

local function fail(message, level)
    error("state_codec: " .. message, level or 3)
end

local function is_integer(value)
    return type(value) == "number" and value % 1 == 0
end

local function make_problem(code, path, expected, received)
    return {
        code = code,
        expected = expected,
        path = path,
        received_type = type(received),
    }
end

local function validate_definition(options)
    if type(options) ~= "table" then
        fail("options must be a table", 3)
    end

    local allowed_keys = {
        migrations = true,
        parse_json = true,
        revision = true,
        schema = true,
        write_json = true,
    }
    for key in next, options do
        if not allowed_keys[key] then
            fail("unknown option key", 3)
        end
    end

    local schema = rawget(options, "schema")
    if type(schema) ~= "string" or
        #schema < 1 or #schema > MAX_SCHEMA_BYTES or
        string.match(schema, "^[a-z][a-z0-9_.:-]*$") == nil then
        fail("schema must be a 1 to 64 byte lowercase identifier", 3)
    end

    local revision = rawget(options, "revision")
    if not is_integer(revision) or revision < 1 or revision > MAX_REVISION then
        fail("revision must be an integer from 1 through 32", 3)
    end
    if type(rawget(options, "parse_json")) ~= "function" then
        fail("parse_json must be a function", 3)
    end
    if type(rawget(options, "write_json")) ~= "function" then
        fail("write_json must be a function", 3)
    end

    local supplied_migrations = rawget(options, "migrations") or {}
    if type(supplied_migrations) ~= "table" or
        getmetatable(supplied_migrations) ~= nil then
        fail("migrations must be a plain table", 3)
    end

    local migrations = {}
    for source_revision, migration in next, supplied_migrations do
        if not is_integer(source_revision) or
            source_revision < 1 or source_revision >= revision or
            type(migration) ~= "function" then
            fail("migrations must contain exactly revisions before current", 3)
        end
        migrations[source_revision] = migration
    end
    for source_revision = 1, revision - 1 do
        if migrations[source_revision] == nil then
            fail("every prior revision requires one migration", 3)
        end
    end

    return {
        migrations = migrations,
        parse_json = options.parse_json,
        revision = revision,
        schema = schema,
        write_json = options.write_json,
    }
end

local function validate_envelope(envelope, null_sentinel)
    if envelope == null_sentinel or type(envelope) ~= "table" or
        getmetatable(envelope) ~= nil then
        return nil, make_problem(
            "decode_failed",
            "envelope",
            "plain object with schema, revision, and state",
            envelope
        )
    end

    local field_count = 0
    for key in next, envelope do
        field_count = field_count + 1
        if key ~= "schema" and key ~= "revision" and key ~= "state" then
            return nil, make_problem(
                "decode_failed",
                "envelope[key]",
                "only schema, revision, and state",
                key
            )
        end
    end
    if field_count ~= 3 or rawget(envelope, "schema") == nil or
        rawget(envelope, "revision") == nil or rawget(envelope, "state") == nil then
        return nil, make_problem(
            "decode_failed",
            "envelope",
            "exactly schema, revision, and state",
            envelope
        )
    end
    return true
end

return function(state_shape)
    local state_codec = {}

    function state_codec.create(options)
        local definition = validate_definition(options)
        local null_sentinel = {}
        local codec = {}

        function codec.encode(_, state)
            local state_copy, state_problem = state_shape.copy_root(state)
            if not state_copy then
                return nil, state_problem
            end

            local writer_ok, serialized = pcall(definition.write_json, {
                revision = definition.revision,
                schema = definition.schema,
                state = state_copy,
            })
            if not writer_ok or type(serialized) ~= "string" then
                return nil, make_problem(
                    "encode_failed",
                    "state",
                    "JSON writer success",
                    serialized
                )
            end
            local within_limit, limit_problem =
                state_shape.scan_serialized(serialized)
            if not within_limit then
                return nil, limit_problem
            end
            return serialized
        end

        function codec.decode(_, serialized)
            if type(serialized) ~= "string" then
                return nil, make_problem(
                    "invalid_argument",
                    "serialized",
                    "string",
                    serialized
                )
            end
            local within_limit, limit_problem =
                state_shape.scan_serialized(serialized)
            if not within_limit then
                return nil, limit_problem
            end

            local parser_ok, envelope = pcall(
                definition.parse_json,
                serialized,
                null_sentinel,
                true
            )
            if not parser_ok or envelope == nil then
                return nil, make_problem(
                    "decode_failed",
                    "serialized",
                    "valid JSON state envelope",
                    serialized
                )
            end

            local envelope_ok, envelope_problem =
                validate_envelope(envelope, null_sentinel)
            if not envelope_ok then
                return nil, envelope_problem
            end

            local stored_schema = rawget(envelope, "schema")
            if type(stored_schema) ~= "string" then
                return nil, make_problem(
                    "decode_failed",
                    "envelope.schema",
                    "schema string",
                    stored_schema
                )
            end
            if stored_schema ~= definition.schema then
                return nil, make_problem(
                    "schema_mismatch",
                    "envelope.schema",
                    "configured schema",
                    stored_schema
                )
            end

            local stored_revision = rawget(envelope, "revision")
            if not is_integer(stored_revision) or stored_revision < 1 or
                stored_revision > definition.revision then
                return nil, make_problem(
                    "revision_unsupported",
                    "envelope.revision",
                    "revision from 1 through configured revision",
                    stored_revision
                )
            end

            local current_state, state_problem = state_shape.copy_root(
                rawget(envelope, "state"),
                null_sentinel
            )
            if not current_state then
                return nil, state_problem
            end

            local from_revision = stored_revision
            for source_revision = stored_revision, definition.revision - 1 do
                local candidate = assert(state_shape.copy_root(current_state))
                local migration_ok, migrated = pcall(
                    definition.migrations[source_revision],
                    candidate
                )
                if not migration_ok then
                    return nil, make_problem(
                        "migration_failed",
                        "migration[" .. source_revision .. "]",
                        "successful migration to next revision",
                        migrated
                    )
                end
                local validated = state_shape.copy_root(migrated)
                if not validated then
                    return nil, make_problem(
                        "migration_failed",
                        "migration[" .. source_revision .. "]",
                        "valid migrated state object",
                        migrated
                    )
                end
                current_state = validated
            end

            return current_state, {
                from_revision = from_revision,
                migrated = from_revision ~= definition.revision,
                revision = definition.revision,
            }
        end

        return codec
    end

    return state_codec
end
