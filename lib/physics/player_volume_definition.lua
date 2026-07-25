local MAXIMUM_COORDINATE = 31000
local POSITION_FIELDS = { "x", "y", "z" }

local function finite_number(value)
    return type(value) == "number" and value == value and
        value ~= math.huge and value ~= -math.huge
end

return function(diagnostics, profile_registry)
    local volume_definition = {}

    local function raise(code, owner, path, expected, received)
        diagnostics.raise(code, {
            consumer = owner,
            operation = "mod.physics.players.volume",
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
                "plain exact player volume table",
                definition
            )
        end
        if getmetatable(definition) ~= nil then
            raise(
                "E_ARGUMENT_VALUE",
                owner,
                "definition",
                "plain exact player volume table without metatable",
                definition
            )
        end
        for key, value in next, definition do
            if key ~= "min" and key ~= "max" and key ~= "profile" then
                raise(
                    "E_ARGUMENT_VALUE",
                    owner,
                    "definition[unknown]",
                    "min, max, or profile field",
                    value
                )
            end
        end
    end

    local function copy_position(owner, source, path)
        if type(source) ~= "table" then
            raise(
                "E_ARGUMENT_TYPE",
                owner,
                path,
                "plain exact position table",
                source
            )
        end
        if getmetatable(source) ~= nil then
            raise(
                "E_ARGUMENT_VALUE",
                owner,
                path,
                "plain exact position table without metatable",
                source
            )
        end
        for key, value in next, source do
            if key ~= "x" and key ~= "y" and key ~= "z" then
                raise(
                    "E_ARGUMENT_VALUE",
                    owner,
                    path .. "[unknown]",
                    "x, y, or z coordinate",
                    value
                )
            end
        end

        local result = {}
        for _, field in ipairs(POSITION_FIELDS) do
            local value = rawget(source, field)
            if type(value) ~= "number" then
                raise(
                    "E_ARGUMENT_TYPE",
                    owner,
                    path .. "." .. field,
                    "finite world coordinate",
                    value
                )
            end
            if not finite_number(value) or
                value < -MAXIMUM_COORDINATE or
                value > MAXIMUM_COORDINATE then
                raise(
                    "E_ARGUMENT_VALUE",
                    owner,
                    path .. "." .. field,
                    "finite coordinate from -31000 through 31000",
                    value
                )
            end
            result[field] = value
        end
        return result
    end

    function volume_definition.build(owner, definition)
        validate_root(owner, definition)
        local minimum = copy_position(
            owner,
            rawget(definition, "min"),
            "definition.min"
        )
        local maximum = copy_position(
            owner,
            rawget(definition, "max"),
            "definition.max"
        )
        for _, field in ipairs(POSITION_FIELDS) do
            if minimum[field] > maximum[field] then
                raise(
                    "E_ARGUMENT_VALUE",
                    owner,
                    "definition." .. field,
                    "minimum coordinate not greater than maximum",
                    minimum[field]
                )
            end
        end

        local profile = profile_registry.resolve(
            owner,
            rawget(definition, "profile")
        )
        if not profile then
            raise(
                "E_ARGUMENT_VALUE",
                owner,
                "definition.profile",
                "profile handle created by the same owner",
                rawget(definition, "profile")
            )
        end
        return {
            max = maximum,
            min = minimum,
            profile = profile,
        }
    end

    return volume_definition
end
