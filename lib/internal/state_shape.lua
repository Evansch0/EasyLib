local MAX_BYTES = 65536
local MAX_DEPTH = 16
local MAX_ENTRIES = 4096
local MAX_KEY_BYTES = 128
local MAX_STRING_BYTES = 16384
local ENVELOPE_ENTRIES = 3

local state_shape = {}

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

local function copy_value(value, path, depth, context)
    if context.forbidden ~= nil and value == context.forbidden then
        return nil, nil, problem(
            "invalid_state",
            path,
            "non-null JSON value",
            value
        )
    end
    if depth > MAX_DEPTH then
        return nil, nil, problem(
            "limit_exceeded",
            path,
            "state depth at most 16 including envelope",
            value
        )
    end

    local value_type = type(value)
    if value_type == "boolean" then
        return value, nil, nil
    end
    if value_type == "number" then
        if value ~= value or value == math.huge or value == -math.huge then
            return nil, nil, problem(
                "invalid_state",
                path,
                "finite number",
                value
            )
        end
        return value, nil, nil
    end
    if value_type == "string" then
        if #value > MAX_STRING_BYTES then
            return nil, nil, problem(
                "limit_exceeded",
                path,
                "string at most 16384 bytes",
                value
            )
        end
        return value, nil, nil
    end
    if value_type ~= "table" then
        return nil, nil, problem(
            "invalid_state",
            path,
            "boolean, finite number, string, array, or object",
            value
        )
    end
    if getmetatable(value) ~= nil then
        return nil, nil, problem(
            "invalid_state",
            path,
            "table without metatable",
            value
        )
    end
    if context.seen[value] then
        return nil, nil, problem(
            "invalid_state",
            path,
            "unique acyclic table identity",
            value
        )
    end
    context.seen[value] = true

    local count = 0
    local maximum_index = 0
    local numeric_keys = 0
    local string_keys = 0
    local object_keys = {}
    for key in next, value do
        count = count + 1
        context.entries = context.entries + 1
        if context.entries > MAX_ENTRIES then
            return nil, nil, problem(
                "limit_exceeded",
                path,
                "at most 4096 entries including envelope",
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
                return nil, nil, problem(
                    "invalid_state",
                    path .. "[key]",
                    "non-empty object key",
                    key
                )
            end
            if #key > MAX_KEY_BYTES then
                return nil, nil, problem(
                    "limit_exceeded",
                    path .. "[key]",
                    "object key at most 128 bytes",
                    key
                )
            end
            object_keys[#object_keys + 1] = key
        else
            return nil, nil, problem(
                "invalid_state",
                path .. "[key]",
                "string key or positive integer array index",
                key
            )
        end
    end

    if count == 0 then
        return nil, nil, problem(
            "invalid_state",
            path,
            "non-empty array or object",
            value
        )
    end
    if numeric_keys > 0 and string_keys > 0 then
        return nil, nil, problem(
            "invalid_state",
            path,
            "array or object without mixed keys",
            value
        )
    end

    local copy = {}
    if numeric_keys > 0 then
        if maximum_index ~= count then
            return nil, nil, problem(
                "invalid_state",
                path,
                "dense array without gaps",
                value
            )
        end
        for index = 1, count do
            local child, _, child_problem = copy_value(
                rawget(value, index),
                child_path(path, index),
                depth + 1,
                context
            )
            if child_problem then
                return nil, nil, child_problem
            end
            copy[index] = child
        end
        return copy, "array", nil
    end

    table.sort(object_keys)
    for _, key in ipairs(object_keys) do
        local child, _, child_problem = copy_value(
            rawget(value, key),
            child_path(path, key),
            depth + 1,
            context
        )
        if child_problem then
            return nil, nil, child_problem
        end
        copy[key] = child
    end
    return copy, "object", nil
end

function state_shape.copy_root(value, forbidden)
    if type(value) ~= "table" then
        return nil, problem(
            "invalid_state",
            "state",
            "non-empty string-keyed object",
            value
        )
    end

    local copy, shape, copy_problem = copy_value(value, "state", 2, {
        entries = ENVELOPE_ENTRIES,
        forbidden = forbidden,
        seen = {},
    })
    if copy_problem then
        return nil, copy_problem
    end
    if shape ~= "object" then
        return nil, problem(
            "invalid_state",
            "state",
            "non-empty string-keyed object",
            value
        )
    end
    return copy
end

function state_shape.scan_serialized(serialized)
    if type(serialized) ~= "string" then
        return nil, problem(
            "invalid_argument",
            "serialized",
            "string",
            serialized
        )
    end
    if #serialized > MAX_BYTES then
        return nil, problem(
            "limit_exceeded",
            "serialized",
            "at most 65536 bytes",
            serialized
        )
    end

    local depth = 0
    local escaped = false
    local in_string = false
    for index = 1, #serialized do
        local byte = string.byte(serialized, index)
        if in_string then
            if escaped then
                escaped = false
            elseif byte == 92 then
                escaped = true
            elseif byte == 34 then
                in_string = false
            end
        elseif byte == 34 then
            in_string = true
        elseif byte == 91 or byte == 123 then
            depth = depth + 1
            if depth > MAX_DEPTH then
                return nil, problem(
                    "limit_exceeded",
                    "serialized",
                    "JSON structural depth at most 16",
                    serialized
                )
            end
        elseif (byte == 93 or byte == 125) and depth > 0 then
            depth = depth - 1
        end
    end
    return true
end

function state_shape.limits()
    return {
        max_bytes = MAX_BYTES,
        max_depth = MAX_DEPTH,
        max_entries = MAX_ENTRIES,
        max_key_bytes = MAX_KEY_BYTES,
        max_string_bytes = MAX_STRING_BYTES,
    }
end

return state_shape
