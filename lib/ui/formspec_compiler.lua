local MAX_FORMSPEC_BYTES = 16384
local OWNED_ROOT_TAGS = {
    "formspec_version[",
    "invsize[",
    "size[",
}

local function problem(code, path, expected)
    return {
        code = code,
        expected = expected,
        path = path,
    }
end

local function encode_quarter(value)
    local scaled = value * 4
    local whole = math.floor(scaled / 4)
    local remainder = scaled % 4
    local suffixes = { "", ".25", ".5", ".75" }
    return tostring(whole) .. suffixes[remainder + 1]
end

local function field_name(id)
    return "easier_value_" .. id
end

local function action_name(id)
    return "easier_action_" .. id
end

local function element_is_inside(record, root)
    if record.kind == "raw" then
        return true
    end
    if record.x > root.width or record.y > root.height then
        return false
    end
    if record.kind == "field" or record.kind == "button" then
        return record.x + record.width <= root.width and
            record.y + record.height <= root.height
    end
    if record.kind == "inventory" then
        return record.x + record.columns <= root.width and
            record.y + record.rows <= root.height
    end
    return true
end

local function inventory_location(location)
    if location == "current_player" then
        return location
    end
    local position = location.position
    return table.concat({
        "nodemeta:",
        position.x,
        ",",
        position.y,
        ",",
        position.z,
    })
end

local function raw_owns_root(fragment)
    for _, root_tag in ipairs(OWNED_ROOT_TAGS) do
        if string.find(fragment, root_tag, 1, true) then
            return true
        end
    end
    return false
end

return function(core)
    local compiler = {}

    local function compile_element(record, context)
        if record.kind == "label" then
            return table.concat({
                "label[",
                encode_quarter(record.x),
                ",",
                encode_quarter(record.y),
                ";",
                core.formspec_escape(record.text),
                "]",
            })
        end
        if record.kind == "field" then
            local name = field_name(record.id)
            context.schema.values[name] = {
                id = record.id,
                kind = "field",
                max_bytes = record.max_bytes,
            }
            context.initial_values[record.id] = record.value
            return table.concat({
                "field[",
                encode_quarter(record.x),
                ",",
                encode_quarter(record.y),
                ";",
                encode_quarter(record.width),
                ",",
                encode_quarter(record.height),
                ";",
                name,
                ";",
                core.formspec_escape(record.label),
                ";",
                core.formspec_escape(record.value),
                "]field_close_on_enter[",
                name,
                ";false]",
            })
        end
        if record.kind == "checkbox" then
            local name = field_name(record.id)
            context.schema.values[name] = {
                id = record.id,
                kind = "checkbox",
            }
            context.initial_values[record.id] = record.value
            return table.concat({
                "checkbox[",
                encode_quarter(record.x),
                ",",
                encode_quarter(record.y),
                ";",
                name,
                ";",
                core.formspec_escape(record.label),
                ";",
                tostring(record.value),
                "]",
            })
        end
        if record.kind == "button" then
            local name = action_name(record.id)
            context.schema.actions[name] = record.id
            return table.concat({
                "button[",
                encode_quarter(record.x),
                ",",
                encode_quarter(record.y),
                ";",
                encode_quarter(record.width),
                ",",
                encode_quarter(record.height),
                ";",
                name,
                ";",
                core.formspec_escape(record.text),
                "]",
            })
        end
        if record.kind == "inventory" then
            return table.concat({
                "list[",
                inventory_location(record.location),
                ";",
                record.list,
                ";",
                encode_quarter(record.x),
                ",",
                encode_quarter(record.y),
                ";",
                record.columns,
                ",",
                record.rows,
                ";",
                record.start,
                "]",
            })
        end
        return record.formspec
    end

    function compiler.compile(invocation, view, event_handlers, version)
        if type(invocation) ~= "table" or type(invocation.inspect) ~= "function" or
            type(event_handlers) ~= "table" then
            return nil, problem(
                "invalid_argument",
                "compiler",
                "view invocation and event-handler map"
            )
        end
        if type(version) ~= "number" or version % 1 ~= 0 or
            version < 1 or version > 10 then
            return nil, problem(
                "invalid_argument",
                "version",
                "integer from 1 through 10"
            )
        end

        local root = invocation.inspect(view)
        if not root or root.kind ~= "form" then
            return nil, problem(
                "invalid_view",
                "view",
                "form handle from this render invocation"
            )
        end

        local context = {
            initial_values = {},
            schema = { actions = {}, values = {} },
        }
        local fragments = {}
        if version > 1 then
            fragments[#fragments + 1] = "formspec_version[" .. version .. "]"
        end
        fragments[#fragments + 1] = table.concat({
            "size[",
            encode_quarter(root.width),
            ",",
            encode_quarter(root.height),
            "]",
        })

        local seen_ids = {}
        for index, handle in ipairs(root.elements) do
            local record = invocation.inspect(handle)
            local path = "view.elements[" .. index .. "]"
            if not record or record.kind == "form" then
                return nil, problem(
                    "invalid_view",
                    path,
                    "element handle from this render invocation"
                )
            end
            if not element_is_inside(record, root) then
                return nil, problem("invalid_view", path, "element within form bounds")
            end

            if record.id then
                if seen_ids[record.id] then
                    return nil, problem("invalid_view", path .. ".id", "unique element ID")
                end
                seen_ids[record.id] = true
            end
            if record.kind == "button" and
                type(event_handlers[record.id]) ~= "function" then
                return nil, problem(
                    "invalid_view",
                    path .. ".id",
                    "button ID with registered event handler"
                )
            end
            if record.kind == "raw" then
                if raw_owns_root(record.formspec) then
                    return nil, problem(
                        "invalid_view",
                        path .. ".formspec",
                        "raw fragment without root or version tags"
                    )
                end
                if record.minimum_version > version then
                    return nil, problem(
                        "client_unsupported",
                        path .. ".minimum_version",
                        "raw fragment supported by selected client version"
                    )
                end
            end
            fragments[#fragments + 1] = compile_element(record, context)
        end

        local formspec = table.concat(fragments)
        if #formspec > MAX_FORMSPEC_BYTES then
            return nil, problem(
                "limit_exceeded",
                "formspec",
                "compiled formspec at most 16384 bytes"
            )
        end
        return {
            formspec = formspec,
            initial_values = context.initial_values,
            schema = context.schema,
            version = version,
        }
    end

    function compiler.copy_result(result)
        local copy = {
            formspec = result.formspec,
            initial_values = {},
            schema = { actions = {}, values = {} },
            version = result.version,
        }
        for id, value in pairs(result.initial_values) do
            copy.initial_values[id] = value
        end
        for name, id in pairs(result.schema.actions) do
            copy.schema.actions[name] = id
        end
        for name, definition in pairs(result.schema.values) do
            local definition_copy = {
                id = definition.id,
                kind = definition.kind,
            }
            if definition.max_bytes ~= nil then
                definition_copy.max_bytes = definition.max_bytes
            end
            copy.schema.values[name] = definition_copy
        end
        return copy
    end

    return compiler
end
