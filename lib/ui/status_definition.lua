local ALLOWED_KEYS = {
    alignment = true,
    color = true,
    offset = true,
    position = true,
    size = true,
    style = true,
    z_index = true,
}

local DEFAULTS = {
    alignment = { x = 0, y = 0 },
    color = 16777215,
    offset = { x = 0, y = 0 },
    position = { x = 0.5, y = 0.08 },
    size = 1,
    style = 0,
    z_index = 100,
}

local function finite_number(value)
    return type(value) == "number" and value == value and
        value ~= math.huge and value ~= -math.huge
end

return function(diagnostics)
    local status_definition = {}

    local function raise(code, owner, path, expected, received)
        diagnostics.raise(code, {
            consumer = owner,
            operation = "mod.ui.status",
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
                "plain exact status definition table",
                definition
            )
        end
        if getmetatable(definition) ~= nil then
            raise(
                "E_ARGUMENT_VALUE",
                owner,
                "definition",
                "plain exact status definition table without metatable",
                definition
            )
        end
        for key, value in next, definition do
            if type(key) ~= "string" or not ALLOWED_KEYS[key] then
                raise(
                    "E_ARGUMENT_VALUE",
                    owner,
                    "definition[unknown]",
                    "known status definition field",
                    value
                )
            end
        end
    end

    local function copy_vector(
        owner,
        definition,
        field,
        minimum,
        maximum,
        fallback
    )
        local source = rawget(definition, field)
        if source == nil then
            return { x = fallback.x, y = fallback.y }
        end
        if type(source) ~= "table" then
            raise(
                "E_ARGUMENT_TYPE",
                owner,
                "definition." .. field,
                "plain exact two-dimensional vector",
                source
            )
        end
        if getmetatable(source) ~= nil then
            raise(
                "E_ARGUMENT_VALUE",
                owner,
                "definition." .. field,
                "plain exact two-dimensional vector without metatable",
                source
            )
        end
        local count = 0
        for key, value in next, source do
            if key ~= "x" and key ~= "y" then
                raise(
                    "E_ARGUMENT_VALUE",
                    owner,
                    "definition." .. field .. "[unknown]",
                    "only x and y vector fields",
                    value
                )
            end
            count = count + 1
        end
        if count ~= 2 then
            raise(
                "E_ARGUMENT_VALUE",
                owner,
                "definition." .. field,
                "exact x and y vector fields",
                source
            )
        end
        local result = {}
        for _, axis in ipairs({ "x", "y" }) do
            local value = rawget(source, axis)
            if type(value) ~= "number" then
                raise(
                    "E_ARGUMENT_TYPE",
                    owner,
                    "definition." .. field .. "." .. axis,
                    "finite bounded number",
                    value
                )
            end
            if not finite_number(value) or value < minimum or
                value > maximum then
                raise(
                    "E_ARGUMENT_VALUE",
                    owner,
                    "definition." .. field .. "." .. axis,
                    string.format(
                        "finite number from %g through %g",
                        minimum,
                        maximum
                    ),
                    value
                )
            end
            result[axis] = value
        end
        return result
    end

    local function copy_integer(
        owner,
        definition,
        field,
        minimum,
        maximum,
        fallback
    )
        local value = rawget(definition, field)
        if value == nil then
            return fallback
        end
        if type(value) ~= "number" then
            raise(
                "E_ARGUMENT_TYPE",
                owner,
                "definition." .. field,
                "bounded integer",
                value
            )
        end
        if not finite_number(value) or value % 1 ~= 0 or
            value < minimum or value > maximum then
            raise(
                "E_ARGUMENT_VALUE",
                owner,
                "definition." .. field,
                string.format(
                    "integer from %g through %g",
                    minimum,
                    maximum
                ),
                value
            )
        end
        return value
    end

    local function copy_size(owner, definition)
        local value = rawget(definition, "size")
        if value == nil then
            return DEFAULTS.size
        end
        if type(value) ~= "number" then
            raise(
                "E_ARGUMENT_TYPE",
                owner,
                "definition.size",
                "finite text scale",
                value
            )
        end
        if not finite_number(value) or value < 0.25 or value > 8 then
            raise(
                "E_ARGUMENT_VALUE",
                owner,
                "definition.size",
                "finite number from 0.25 through 8",
                value
            )
        end
        return value
    end

    function status_definition.build(owner, definition)
        validate_root(owner, definition)
        return {
            alignment = copy_vector(
                owner,
                definition,
                "alignment",
                -1,
                1,
                DEFAULTS.alignment
            ),
            color = copy_integer(
                owner,
                definition,
                "color",
                0,
                4294967295,
                DEFAULTS.color
            ),
            offset = copy_vector(
                owner,
                definition,
                "offset",
                -32768,
                32767,
                DEFAULTS.offset
            ),
            position = copy_vector(
                owner,
                definition,
                "position",
                0,
                1,
                DEFAULTS.position
            ),
            size = copy_size(owner, definition),
            style = copy_integer(
                owner,
                definition,
                "style",
                0,
                7,
                DEFAULTS.style
            ),
            z_index = copy_integer(
                owner,
                definition,
                "z_index",
                -32768,
                32767,
                DEFAULTS.z_index
            ),
        }
    end

    function status_definition.engine(style, marker, text)
        return {
            alignment = {
                x = style.alignment.x,
                y = style.alignment.y,
            },
            name = marker,
            number = style.color,
            offset = {
                x = style.offset.x,
                y = style.offset.y,
            },
            position = {
                x = style.position.x,
                y = style.position.y,
            },
            size = { x = style.size, y = 0 },
            style = style.style,
            text = text,
            type = "text",
            z_index = style.z_index,
        }
    end

    return status_definition
end
