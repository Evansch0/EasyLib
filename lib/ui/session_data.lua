local MAX_DEPTH = 8
local MAX_ENTRIES = 1024
local MAX_KEY_BYTES = 128
local MAX_STRING_BYTES = 16384

local session_data = {}

local function problem(code, path, expected, received)
    return {
        code = code,
        expected = expected,
        path = path,
        received_type = type(received),
    }
end

local function child_path(path, key)
    if type(key) == "number" then
        return path .. "[" .. key .. "]"
    end
    if string.match(key, "^[a-z][a-z0-9_]*$") then
        return path .. "." .. key
    end
    return path .. "[key]"
end

local function inspect_table(value, path, context)
    local count = 0
    local maximum_index = 0
    local numeric_keys = 0
    local string_keys = 0
    local object_keys = {}

    for key in next, value do
        count = count + 1
        context.entries = context.entries + 1
        if context.entries > MAX_ENTRIES then
            return nil, problem(
                "limit_exceeded",
                path,
                "at most 1024 entries",
                value
            )
        end

        if type(key) == "number" and key >= 1 and key % 1 == 0 then
            numeric_keys = numeric_keys + 1
            if key > maximum_index then
                maximum_index = key
            end
        elseif type(key) == "string" then
            string_keys = string_keys + 1
            if key == "" then
                return nil, problem(
                    "invalid_data",
                    path .. "[key]",
                    "non-empty object key",
                    key
                )
            end
            if #key > MAX_KEY_BYTES then
                return nil, problem(
                    "limit_exceeded",
                    path .. "[key]",
                    "object key at most 128 bytes",
                    key
                )
            end
            object_keys[#object_keys + 1] = key
        else
            return nil, problem(
                "invalid_data",
                path .. "[key]",
                "string key or positive integer array index",
                key
            )
        end
    end

    if numeric_keys > 0 and string_keys > 0 then
        return nil, problem(
            "invalid_data",
            path,
            "array or object without mixed keys",
            value
        )
    end
    if numeric_keys > 0 and maximum_index ~= count then
        return nil, problem(
            "invalid_data",
            path,
            "dense array without gaps",
            value
        )
    end

    table.sort(object_keys)
    return {
        count = count,
        is_array = numeric_keys > 0,
        object_keys = object_keys,
    }
end

local function copy_value(value, path, depth, context)
    local value_type = type(value)
    if value_type == "boolean" then
        return value
    end
    if value_type == "number" then
        if value ~= value or value == math.huge or value == -math.huge then
            return nil, problem("invalid_data", path, "finite number", value)
        end
        return value
    end
    if value_type == "string" then
        if #value > MAX_STRING_BYTES then
            return nil, problem(
                "limit_exceeded",
                path,
                "string at most 16384 bytes",
                value
            )
        end
        return value
    end
    if value_type ~= "table" then
        return nil, problem(
            "invalid_data",
            path,
            "boolean, finite number, string, array, or object",
            value
        )
    end
    if depth > MAX_DEPTH then
        return nil, problem(
            "limit_exceeded",
            path,
            "table depth at most 8",
            value
        )
    end
    if getmetatable(value) ~= nil then
        return nil, problem("invalid_data", path, "plain table", value)
    end
    if context.seen[value] then
        return nil, problem(
            "invalid_data",
            path,
            "unique acyclic table identity",
            value
        )
    end
    context.seen[value] = true

    local shape, shape_problem = inspect_table(value, path, context)
    if shape_problem then
        return nil, shape_problem
    end

    local copy = {}
    if shape.is_array then
        for index = 1, shape.count do
            local child, child_problem = copy_value(
                rawget(value, index),
                child_path(path, index),
                depth + 1,
                context
            )
            if child_problem then
                return nil, child_problem
            end
            copy[index] = child
        end
        return copy, nil, "array"
    end

    for _, key in ipairs(shape.object_keys) do
        local child, child_problem = copy_value(
            rawget(value, key),
            child_path(path, key),
            depth + 1,
            context
        )
        if child_problem then
            return nil, child_problem
        end
        copy[key] = child
    end
    return copy, nil, "object"
end

function session_data.copy(value)
    if value == nil then
        return {}
    end
    if type(value) ~= "table" then
        return nil, problem(
            "invalid_data",
            "data",
            "string-keyed object",
            value
        )
    end

    local copy, copy_problem, shape = copy_value(value, "data", 1, {
        entries = 0,
        seen = {},
    })
    if copy_problem then
        return nil, copy_problem
    end
    if shape ~= "object" then
        return nil, problem(
            "invalid_data",
            "data",
            "string-keyed object",
            value
        )
    end
    return copy
end

local function values_are_equal(left, right, seen)
    if type(left) ~= type(right) then
        return false
    end
    if type(left) ~= "table" then
        return left == right
    end
    if left == right then
        return true
    end

    seen[left] = seen[left] or {}
    if seen[left][right] then
        return true
    end
    seen[left][right] = true

    for key, value in pairs(left) do
        if not values_are_equal(value, right[key], seen) then
            return false
        end
    end
    for key in pairs(right) do
        if left[key] == nil then
            return false
        end
    end
    return true
end

function session_data.equal(left, right)
    return values_are_equal(left, right, {})
end

function session_data.limits()
    return {
        max_depth = MAX_DEPTH,
        max_entries = MAX_ENTRIES,
        max_key_bytes = MAX_KEY_BYTES,
        max_string_bytes = MAX_STRING_BYTES,
    }
end

return session_data
