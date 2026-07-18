local MAX_FEATURE_COUNT = 128
local MAX_FEATURE_NAME_BYTES = 128

local function arrays_are_equal(left, right)
    if #left ~= #right then
        return false
    end
    for index = 1, #left do
        if left[index] ~= right[index] then
            return false
        end
    end
    return true
end

return function(diagnostics)
    local validation = {}

    local function raise(code, consumer, path, expected, received)
        diagnostics.raise(code, {
            consumer = consumer,
            operation = "easier.mod",
            path = path,
            expected = expected,
            received = received,
        }, 4)
    end

    local function validate_mod_name(name)
        if type(name) ~= "string" then
            raise("E_ARGUMENT_TYPE", "<unknown>", "name", "string", name)
        end
        if name == "" or not string.match(name, "^[a-z0-9_]+$") then
            raise(
                "E_ARGUMENT_VALUE",
                "<unknown>",
                "name",
                "non-empty Luanti mod name",
                name
            )
        end
        return name
    end

    local function validate_feature_array(consumer, options, field_name)
        local value = rawget(options, field_name)
        local field_path = "options." .. field_name
        if value == nil then
            return {}
        end
        if type(value) ~= "table" then
            raise("E_ARGUMENT_TYPE", consumer, field_path, "array", value)
        end

        local count = 0
        local maximum_index = 0
        for key in next, value do
            if type(key) ~= "number" or key < 1 or key % 1 ~= 0 then
                raise(
                    "E_ARGUMENT_VALUE",
                    consumer,
                    field_path,
                    "dense array with integer keys",
                    value
                )
            end
            count = count + 1
            if key > maximum_index then
                maximum_index = key
            end
        end

        if count ~= maximum_index then
            raise(
                "E_ARGUMENT_VALUE",
                consumer,
                field_path,
                "dense array without gaps",
                value
            )
        end
        if count > MAX_FEATURE_COUNT then
            raise(
                "E_ARGUMENT_VALUE",
                consumer,
                field_path,
                "at most 128 capability names",
                value
            )
        end

        local copy = {}
        local seen = {}
        for index = 1, count do
            local feature_name = rawget(value, index)
            local feature_path = field_path .. "[" .. index .. "]"
            if type(feature_name) ~= "string" then
                raise(
                    "E_ARGUMENT_TYPE",
                    consumer,
                    feature_path,
                    "capability name string",
                    feature_name
                )
            end
            if feature_name == "" or #feature_name > MAX_FEATURE_NAME_BYTES or
                not string.match(feature_name, "^[a-z0-9_]+$") then
                raise(
                    "E_ARGUMENT_VALUE",
                    consumer,
                    feature_path,
                    "1 to 128 byte core feature name",
                    feature_name
                )
            end
            if seen[feature_name] then
                raise(
                    "E_DUPLICATE_CAPABILITY",
                    consumer,
                    feature_path,
                    "unique capability name",
                    feature_name
                )
            end
            seen[feature_name] = true
            copy[index] = feature_name
        end

        table.sort(copy)
        return copy
    end

    function validation.validate_mod_request(name, options)
        local consumer = validate_mod_name(name)
        if options == nil then
            options = {}
        elseif type(options) ~= "table" then
            raise("E_ARGUMENT_TYPE", consumer, "options", "table", options)
        end

        for key, value in next, options do
            if key ~= "requires" and key ~= "optional" then
                local path = type(key) == "string" and
                    "options." .. key or "options[unknown]"
                raise("E_ARGUMENT_VALUE", consumer, path, "requires or optional", value)
            end
        end

        local requires = validate_feature_array(consumer, options, "requires")
        local optional = validate_feature_array(consumer, options, "optional")
        local required_names = {}
        for _, feature_name in ipairs(requires) do
            required_names[feature_name] = true
        end
        for index, feature_name in ipairs(optional) do
            if required_names[feature_name] then
                raise(
                    "E_DUPLICATE_CAPABILITY",
                    consumer,
                    "options.optional[" .. index .. "]",
                    "capability absent from requires",
                    feature_name
                )
            end
        end

        return {
            name = consumer,
            optional = optional,
            requires = requires,
        }
    end

    function validation.requests_are_equal(left, right)
        return left.name == right.name and
            arrays_are_equal(left.requires, right.requires) and
            arrays_are_equal(left.optional, right.optional)
    end

    return validation
end
