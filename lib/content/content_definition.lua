local MAX_DESCRIPTION_BYTES = 4096
local MAX_GROUP_COUNT = 128
local MAX_GROUP_NAME_BYTES = 128
local MAX_GROUP_RATING = 32767

return function(diagnostics, definition_copy)
    local content_definition = {}

    local function raise(code, consumer, operation, path, expected, received)
        diagnostics.raise(code, {
            consumer = consumer,
            operation = operation,
            path = path,
            expected = expected,
            received = received,
        }, 4)
    end

    function content_definition.validate_root(
        consumer,
        definition,
        operation,
        allowed_fields,
        field_expectation
    )
        if type(definition) ~= "table" then
            raise(
                "E_ARGUMENT_TYPE",
                consumer,
                operation,
                "definition",
                "plain table",
                definition
            )
        end
        if getmetatable(definition) ~= nil then
            raise(
                "E_ARGUMENT_VALUE",
                consumer,
                operation,
                "definition",
                "table without metatable",
                definition
            )
        end

        for key in next, definition do
            if type(key) ~= "string" or not allowed_fields[key] then
                raise(
                    "E_ARGUMENT_VALUE",
                    consumer,
                    operation,
                    "definition[key]",
                    field_expectation,
                    key
                )
            end
        end
    end

    function content_definition.copy_required_string(
        consumer,
        definition,
        operation,
        field,
        maximum_bytes
    )
        maximum_bytes = maximum_bytes or MAX_DESCRIPTION_BYTES
        local value = rawget(definition, field)
        local path = "definition." .. field
        if type(value) ~= "string" then
            raise(
                "E_ARGUMENT_TYPE",
                consumer,
                operation,
                path,
                "string",
                value
            )
        end
        if value == "" or #value > maximum_bytes then
            raise(
                "E_ARGUMENT_VALUE",
                consumer,
                operation,
                path,
                "string from 1 through " .. maximum_bytes .. " bytes",
                value
            )
        end
        return value
    end

    local function collect_group_keys(consumer, groups, operation)
        local keys = {}
        for key in next, groups do
            if type(key) ~= "string" or key == "" or
                #key > MAX_GROUP_NAME_BYTES or
                not string.match(key, "^[a-z0-9][a-z0-9_]*$") then
                raise(
                    "E_ARGUMENT_VALUE",
                    consumer,
                    operation,
                    "definition.groups[key]",
                    "1 to 128 byte lowercase group name",
                    key
                )
            end
            keys[#keys + 1] = key
        end
        if #keys > MAX_GROUP_COUNT then
            raise(
                "E_ARGUMENT_VALUE",
                consumer,
                operation,
                "definition.groups",
                "at most 128 group ratings",
                groups
            )
        end
        table.sort(keys)
        return keys
    end

    local function copy_group_ratings(consumer, groups, operation, keys)
        local copy = {}
        local copied_count = 0
        for _, key in ipairs(keys) do
            local rating = rawget(groups, key)
            if type(rating) ~= "number" then
                raise(
                    "E_ARGUMENT_TYPE",
                    consumer,
                    operation,
                    "definition.groups[value]",
                    "integer rating",
                    rating
                )
            end
            if rating ~= rating or rating == math.huge or rating == -math.huge or
                rating % 1 ~= 0 or math.abs(rating) > MAX_GROUP_RATING then
                raise(
                    "E_ARGUMENT_VALUE",
                    consumer,
                    operation,
                    "definition.groups[value]",
                    "integer from -32767 through 32767",
                    rating
                )
            end
            if rating ~= 0 then
                copy[key] = rating
                copied_count = copied_count + 1
            end
        end
        return copy, copied_count
    end

    function content_definition.copy_groups(consumer, definition, operation)
        local groups = rawget(definition, "groups")
        if groups == nil then
            return {}, 0
        end
        if type(groups) ~= "table" then
            raise(
                "E_ARGUMENT_TYPE",
                consumer,
                operation,
                "definition.groups",
                "plain string map",
                groups
            )
        end
        if getmetatable(groups) ~= nil then
            raise(
                "E_ARGUMENT_VALUE",
                consumer,
                operation,
                "definition.groups",
                "table without metatable",
                groups
            )
        end

        return copy_group_ratings(
            consumer,
            groups,
            operation,
            collect_group_keys(consumer, groups, operation)
        )
    end

    function content_definition.copy_raw(
        consumer,
        definition,
        reserved_entries,
        operation,
        additional_reserved_fields
    )
        local raw = rawget(definition, "raw")
        if raw == nil then
            raw = {}
        elseif type(raw) ~= "table" then
            raise(
                "E_ARGUMENT_TYPE",
                consumer,
                operation,
                "definition.raw",
                "plain table",
                raw
            )
        end

        if additional_reserved_fields then
            for key in next, raw do
                if additional_reserved_fields[key] then
                    raise(
                        "E_ARGUMENT_VALUE",
                        consumer,
                        operation,
                        "definition.raw[key]",
                        "non-reserved raw field name",
                        key
                    )
                end
            end
        end

        local copy, copy_problem = definition_copy.copy_root(
            raw,
            reserved_entries
        )
        if copy_problem then
            raise(
                "E_ARGUMENT_VALUE",
                consumer,
                operation,
                copy_problem.path,
                copy_problem.expected,
                copy_problem.received
            )
        end
        return copy
    end

    function content_definition.merge_raw(engine_definition, raw)
        local keys = {}
        for key in next, raw do
            keys[#keys + 1] = key
        end
        table.sort(keys)
        for _, key in ipairs(keys) do
            engine_definition[key] = rawget(raw, key)
        end
        return engine_definition
    end

    return content_definition
end
