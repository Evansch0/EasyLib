local BOOLEAN_FIELDS = {
    "new_move",
    "sneak",
    "sneak_glitch",
}

local NUMERIC_FIELDS = {
    "acceleration_air",
    "acceleration_default",
    "acceleration_fast",
    "gravity",
    "jump",
    "liquid_fluidity",
    "liquid_fluidity_smooth",
    "liquid_sink",
    "speed",
    "speed_climb",
    "speed_crouch",
    "speed_fast",
    "speed_walk",
}

local MAX_FACTOR = 16
local MAX_PRIORITY = 32767
local MIN_PRIORITY = -32768

local function allowed_keys()
    local allowed = { priority = true }
    for _, field in ipairs(NUMERIC_FIELDS) do
        allowed[field] = true
    end
    for _, field in ipairs(BOOLEAN_FIELDS) do
        allowed[field] = true
    end
    return allowed
end

local ALLOWED_KEYS = allowed_keys()

local function finite_number(value)
    return type(value) == "number" and value == value and
        value ~= math.huge and value ~= -math.huge
end

return function(diagnostics)
    local profile_definition = {
        boolean_fields = BOOLEAN_FIELDS,
        numeric_fields = NUMERIC_FIELDS,
    }

    local function raise(code, owner, path, expected, received)
        diagnostics.raise(code, {
            consumer = owner,
            operation = "mod.physics.players.profile",
            path = path,
            expected = expected,
            received = received,
        }, 5)
    end

    local function validate_root(owner, definition)
        if type(definition) ~= "table" then
            raise(
                "E_ARGUMENT_TYPE",
                owner,
                "definition",
                "plain exact profile table",
                definition
            )
        end
        if getmetatable(definition) ~= nil then
            raise(
                "E_ARGUMENT_VALUE",
                owner,
                "definition",
                "plain exact profile table without metatable",
                definition
            )
        end
        for key, value in next, definition do
            if type(key) ~= "string" or not ALLOWED_KEYS[key] then
                raise(
                    "E_ARGUMENT_VALUE",
                    owner,
                    "definition[unknown]",
                    "known profile field",
                    value
                )
            end
        end
    end

    local function copy_numeric(owner, definition, result)
        local count = 0
        for _, field in ipairs(NUMERIC_FIELDS) do
            local value = rawget(definition, field)
            if value ~= nil then
                if type(value) ~= "number" then
                    raise(
                        "E_ARGUMENT_TYPE",
                        owner,
                        "definition." .. field,
                        "finite numeric factor",
                        value
                    )
                end
                local minimum = field == "liquid_fluidity" and 1 or 0
                if not finite_number(value) or value < minimum or
                    value > MAX_FACTOR then
                    raise(
                        "E_ARGUMENT_VALUE",
                        owner,
                        "definition." .. field,
                        string.format(
                            "finite factor from %d through %d",
                            minimum,
                            MAX_FACTOR
                        ),
                        value
                    )
                end
                result[field] = value
                count = count + 1
            end
        end
        return count
    end

    local function copy_booleans(owner, definition, result)
        local count = 0
        for _, field in ipairs(BOOLEAN_FIELDS) do
            local value = rawget(definition, field)
            if value ~= nil then
                if type(value) ~= "boolean" then
                    raise(
                        "E_ARGUMENT_TYPE",
                        owner,
                        "definition." .. field,
                        "boolean",
                        value
                    )
                end
                result[field] = value
                count = count + 1
            end
        end
        return count
    end

    local function copy_priority(owner, definition, result)
        local priority = rawget(definition, "priority")
        if priority == nil then
            result.priority = 0
            return
        end
        if type(priority) ~= "number" then
            raise(
                "E_ARGUMENT_TYPE",
                owner,
                "definition.priority",
                "bounded integer",
                priority
            )
        end
        if not finite_number(priority) or priority % 1 ~= 0 or
            priority < MIN_PRIORITY or priority > MAX_PRIORITY then
            raise(
                "E_ARGUMENT_VALUE",
                owner,
                "definition.priority",
                "integer from -32768 through 32767",
                priority
            )
        end
        result.priority = priority
    end

    function profile_definition.build(owner, definition)
        validate_root(owner, definition)
        local result = {}
        local count = copy_numeric(owner, definition, result)
        count = count + copy_booleans(owner, definition, result)
        if count == 0 then
            raise(
                "E_ARGUMENT_VALUE",
                owner,
                "definition",
                "at least one physics override field",
                definition
            )
        end
        copy_priority(owner, definition, result)
        return result
    end

    return profile_definition
end
