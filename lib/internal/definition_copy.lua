local MAX_DEPTH = 16
local MAX_ENTRIES = 4096
local MAX_NESTED_KEY_BYTES = 256
local MAX_ROOT_KEY_BYTES = 128
local MAX_STRING_BYTES = 16384

local FORBIDDEN_ROOT_KEYS = {
    description = true,
    groups = true,
    mod_origin = true,
    name = true,
    raw = true,
    tiles = true,
    type = true,
}

local KEY_TYPE_RANK = {
    boolean = 1,
    number = 2,
    string = 3,
}

local definition_copy = {}

local function problem(code, path, expected, received)
    return {
        code = code,
        expected = expected,
        path = path,
        received = received,
        received_type = type(received),
    }
end

local function is_finite(value)
    return value == value and value ~= math.huge and value ~= -math.huge
end

local function keys_before(left, right)
    local left_type = type(left)
    local right_type = type(right)
    local left_rank = KEY_TYPE_RANK[left_type]
    local right_rank = KEY_TYPE_RANK[right_type]

    if left_rank ~= right_rank then
        return left_rank < right_rank
    end
    if left_type == "boolean" then
        return left == false and right == true
    end
    return left < right
end

local function collect_keys(value, is_root, context)
    local keys = {}
    local key_limit = is_root and MAX_ROOT_KEY_BYTES or MAX_NESTED_KEY_BYTES
    local key_expectation = is_root and
        "string raw field name" or
        "boolean, finite number, or string key"

    for key in next, value do
        local key_type = type(key)
        if is_root and key_type ~= "string" then
            return nil, problem(
                "invalid_definition",
                "definition.raw[key]",
                key_expectation,
                key
            )
        end
        if not is_root and KEY_TYPE_RANK[key_type] == nil then
            return nil, problem(
                "invalid_definition",
                "definition.raw[key]",
                key_expectation,
                key
            )
        end
        if key_type == "number" and not is_finite(key) then
            return nil, problem(
                "invalid_definition",
                "definition.raw[key]",
                key_expectation,
                key
            )
        end
        if key_type == "string" and #key > key_limit then
            return nil, problem(
                "limit_exceeded",
                "definition.raw[key]",
                "raw key within byte limit",
                key
            )
        end
        keys[#keys + 1] = key
    end

    if context.entries + #keys > MAX_ENTRIES then
        return nil, problem(
            "limit_exceeded",
            "definition.raw",
            "at most 4096 complete-definition entries",
            value
        )
    end
    context.entries = context.entries + #keys
    table.sort(keys, keys_before)
    return keys
end

local function copy_value(value, depth, context, is_root)
    local value_type = type(value)
    if value_type == "boolean" or value_type == "function" then
        return value
    end
    if value_type == "number" then
        if not is_finite(value) then
            return nil, problem(
                "invalid_definition",
                "definition.raw[value]",
                "finite number",
                value
            )
        end
        return value
    end
    if value_type == "string" then
        if #value > MAX_STRING_BYTES then
            return nil, problem(
                "limit_exceeded",
                "definition.raw[value]",
                "string at most 16384 bytes",
                value
            )
        end
        return value
    end
    if value_type ~= "table" then
        return nil, problem(
            "invalid_definition",
            "definition.raw[value]",
            "boolean, finite number, string, function, or plain table",
            value
        )
    end
    if depth > MAX_DEPTH then
        return nil, problem(
            "limit_exceeded",
            "definition.raw[value]",
            "complete-definition table depth at most 16",
            value
        )
    end
    if getmetatable(value) ~= nil then
        return nil, problem(
            "invalid_definition",
            is_root and "definition.raw" or "definition.raw[value]",
            "table without metatable",
            value
        )
    end
    if context.seen[value] then
        return nil, problem(
            "invalid_definition",
            "definition.raw[value]",
            "unique acyclic table identity",
            value
        )
    end
    context.seen[value] = true

    local keys, key_problem = collect_keys(value, is_root, context)
    if key_problem then
        return nil, key_problem
    end

    local copy = {}
    for _, key in ipairs(keys) do
        if is_root and FORBIDDEN_ROOT_KEYS[key] then
            return nil, problem(
                "invalid_definition",
                "definition.raw[key]",
                "non-reserved raw field name",
                key
            )
        end

        local child, child_problem = copy_value(
            rawget(value, key),
            depth + 1,
            context,
            false
        )
        if child_problem then
            return nil, child_problem
        end
        copy[key] = child
    end
    return copy
end

function definition_copy.copy_root(value, reserved_entries)
    if reserved_entries == nil then
        reserved_entries = 1
    end
    if type(reserved_entries) ~= "number" or reserved_entries % 1 ~= 0 or
        reserved_entries < 1 then
        return nil, problem(
            "invalid_definition",
            "definition",
            "positive integer reserved-entry count",
            reserved_entries
        )
    end
    if reserved_entries > MAX_ENTRIES then
        return nil, problem(
            "limit_exceeded",
            "definition",
            "at most 4096 complete-definition entries",
            reserved_entries
        )
    end
    if type(value) ~= "table" then
        return nil, problem(
            "invalid_definition",
            "definition.raw",
            "plain table",
            value
        )
    end

    return copy_value(value, 1, {
        entries = reserved_entries,
        seen = {},
    }, true)
end

return definition_copy
