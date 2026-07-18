local MAX_ELEMENTS = 128
local MAX_ID_BYTES = 64
local MAX_INVENTORY_DIMENSION = 16
local MAX_INVENTORY_START = 32767
local MAX_LIST_NAME_BYTES = 64
local MAX_NODE_COORDINATE = 32767
local MIN_NODE_COORDINATE = -32768
local MAX_RAW_BYTES = 16384
local MAX_TEXT_BYTES = 4096
local MAX_VALUE_BYTES = 16384

local function is_finite(value)
    return value == value and value ~= math.huge and value ~= -math.huge
end

local function is_integer(value)
    return type(value) == "number" and is_finite(value) and value % 1 == 0
end

return function(diagnostics)
    local view_factory = {}

    function view_factory.create(consumer, allow_raw)
        local records = {}
        local methods = {}

        local function raise(code, operation, path, expected, received)
            diagnostics.raise(code, {
                consumer = consumer,
                operation = operation,
                path = path,
                expected = expected,
                received = received,
            }, 5)
        end

        local function require_options(operation, options, allowed)
            if type(options) ~= "table" then
                raise("E_ARGUMENT_TYPE", operation, "options", "plain table", options)
            end
            if getmetatable(options) ~= nil then
                raise("E_ARGUMENT_TYPE", operation, "options", "plain table", options)
            end
            for key, value in next, options do
                if type(key) ~= "string" or not allowed[key] then
                    local path = type(key) == "string" and
                        "options." .. key or "options[unknown]"
                    raise(
                        "E_ARGUMENT_VALUE",
                        operation,
                        path,
                        "documented option name",
                        value
                    )
                end
            end
        end

        local function require_present(operation, options, name)
            local value = rawget(options, name)
            if value == nil then
                raise(
                    "E_ARGUMENT_VALUE",
                    operation,
                    "options." .. name,
                    "required value",
                    value
                )
            end
            return value
        end

        local function require_string(operation, options, name, default)
            local value = rawget(options, name)
            if value == nil then
                value = default
            end
            if type(value) ~= "string" then
                raise(
                    "E_ARGUMENT_TYPE",
                    operation,
                    "options." .. name,
                    "string",
                    value
                )
            end
            if #value > MAX_TEXT_BYTES then
                raise(
                    "E_ARGUMENT_VALUE",
                    operation,
                    "options." .. name,
                    "string at most 4096 bytes",
                    value
                )
            end
            return value
        end

        local function require_id(operation, options)
            local value = require_present(operation, options, "id")
            if type(value) ~= "string" then
                raise("E_ARGUMENT_TYPE", operation, "options.id", "identifier string", value)
            end
            if #value < 1 or #value > MAX_ID_BYTES or
                not string.match(value, "^[a-z][a-z0-9_]*$") then
                raise(
                    "E_ARGUMENT_VALUE",
                    operation,
                    "options.id",
                    "1 to 64 byte lowercase identifier",
                    value
                )
            end
            return value
        end

        local function copy_node_position(operation, position)
            if type(position) ~= "table" or getmetatable(position) ~= nil then
                raise(
                    "E_ARGUMENT_VALUE",
                    operation,
                    "options.location.position",
                    "plain signed-16-bit node position",
                    position
                )
            end
            local count = 0
            local copy = {}
            for key, value in next, position do
                if key ~= "x" and key ~= "y" and key ~= "z" then
                    raise(
                        "E_ARGUMENT_VALUE",
                        operation,
                        "options.location.position[key]",
                        "only x, y, and z",
                        key
                    )
                end
                if not is_integer(value) or value < MIN_NODE_COORDINATE or
                    value > MAX_NODE_COORDINATE then
                    raise(
                        "E_ARGUMENT_VALUE",
                        operation,
                        "options.location.position." .. key,
                        "integer from -32768 through 32767",
                        value
                    )
                end
                copy[key] = value
                count = count + 1
            end
            if count ~= 3 or copy.x == nil or copy.y == nil or copy.z == nil then
                raise(
                    "E_ARGUMENT_VALUE",
                    operation,
                    "options.location.position",
                    "exact x, y, and z coordinates",
                    position
                )
            end
            return copy
        end

        local function copy_inventory_location(operation, options)
            local location = require_present(operation, options, "location")
            if location == "current_player" then
                return location
            end
            if type(location) ~= "table" or getmetatable(location) ~= nil then
                raise(
                    "E_ARGUMENT_VALUE",
                    operation,
                    "options.location",
                    "current_player or plain node location",
                    location
                )
            end
            local count = 0
            for key in next, location do
                if key ~= "position" and key ~= "type" then
                    raise(
                        "E_ARGUMENT_VALUE",
                        operation,
                        "options.location[key]",
                        "only type and position",
                        key
                    )
                end
                count = count + 1
            end
            if count ~= 2 or rawget(location, "type") ~= "node" then
                raise(
                    "E_ARGUMENT_VALUE",
                    operation,
                    "options.location",
                    "exact node location",
                    location
                )
            end
            return {
                position = copy_node_position(
                    operation,
                    rawget(location, "position")
                ),
                type = "node",
            }
        end

        local function require_inventory_dimension(operation, options, name)
            local value = require_present(operation, options, name)
            if not is_integer(value) or value < 1 or
                value > MAX_INVENTORY_DIMENSION then
                raise(
                    "E_ARGUMENT_VALUE",
                    operation,
                    "options." .. name,
                    "integer from 1 through 16",
                    value
                )
            end
            return value
        end

        local function require_list_name(operation, options)
            local value = require_present(operation, options, "list")
            if type(value) ~= "string" then
                raise(
                    "E_ARGUMENT_TYPE",
                    operation,
                    "options.list",
                    "lowercase list identifier",
                    value
                )
            end
            if #value < 1 or #value > MAX_LIST_NAME_BYTES or
                not string.match(value, "^[a-z][a-z0-9_]*$") then
                raise(
                    "E_ARGUMENT_VALUE",
                    operation,
                    "options.list",
                    "1 to 64 byte lowercase identifier",
                    value
                )
            end
            return value
        end

        local function require_quarter(operation, options, name, positive)
            local value = require_present(operation, options, name)
            if type(value) ~= "number" then
                raise("E_ARGUMENT_TYPE", operation, "options." .. name, "number", value)
            end
            local minimum = positive and 0.25 or 0
            if not is_finite(value) or value < minimum or value > 64 or
                value * 4 % 1 ~= 0 then
                local expected = positive and
                    "quarter-unit number from 0.25 through 64" or
                    "quarter-unit number from 0 through 64"
                raise("E_ARGUMENT_VALUE", operation, "options." .. name, expected, value)
            end
            return value
        end

        local function make_handle(record)
            local handle = {}
            records[handle] = record
            setmetatable(handle, {
                __metatable = "easier UI view handle",
                __newindex = function(_, _, value)
                    raise(
                        "E_READ_ONLY",
                        "assign",
                        "view",
                        "immutable UI view handle",
                        value
                    )
                end,
                __tostring = function()
                    return "easier UI view handle"
                end,
            })
            return handle
        end

        local function require_elements(operation, elements)
            if type(elements) ~= "table" or getmetatable(elements) ~= nil then
                raise("E_ARGUMENT_TYPE", operation, "elements", "dense handle array", elements)
            end

            local count = 0
            local maximum_index = 0
            for key in next, elements do
                if type(key) ~= "number" or key < 1 or key % 1 ~= 0 then
                    raise(
                        "E_ARGUMENT_VALUE",
                        operation,
                        "elements",
                        "dense handle array",
                        elements
                    )
                end
                count = count + 1
                if key > maximum_index then
                    maximum_index = key
                end
            end
            if count ~= maximum_index or count > MAX_ELEMENTS then
                raise(
                    "E_ARGUMENT_VALUE",
                    operation,
                    "elements",
                    "dense array of at most 128 handles",
                    elements
                )
            end

            local copy = {}
            for index = 1, count do
                local handle = rawget(elements, index)
                local record = records[handle]
                if not record or record.kind == "form" then
                    raise(
                        "E_ARGUMENT_TYPE",
                        operation,
                        "elements[" .. index .. "]",
                        "element handle from this render invocation",
                        handle
                    )
                end
                copy[index] = handle
            end
            return copy
        end

        -- @public ui.form
        function methods.form(options, elements)
            local operation = "ui.form"
            require_options(operation, options, { height = true, width = true })
            return make_handle({
                elements = require_elements(operation, elements),
                height = require_quarter(operation, options, "height", true),
                kind = "form",
                width = require_quarter(operation, options, "width", true),
            })
        end

        -- @public ui.label
        function methods.label(options)
            local operation = "ui.label"
            require_options(operation, options, { text = true, x = true, y = true })
            return make_handle({
                kind = "label",
                text = require_string(operation, options, "text"),
                x = require_quarter(operation, options, "x", false),
                y = require_quarter(operation, options, "y", false),
            })
        end

        -- @public ui.field
        function methods.field(options)
            local operation = "ui.field"
            require_options(operation, options, {
                height = true,
                id = true,
                label = true,
                max_bytes = true,
                value = true,
                width = true,
                x = true,
                y = true,
            })
            local max_bytes = rawget(options, "max_bytes")
            if max_bytes == nil then
                max_bytes = 1024
            end
            if type(max_bytes) ~= "number" or max_bytes % 1 ~= 0 or
                max_bytes < 0 or max_bytes > MAX_VALUE_BYTES then
                raise(
                    "E_ARGUMENT_VALUE",
                    operation,
                    "options.max_bytes",
                    "integer from 0 through 16384",
                    max_bytes
                )
            end
            local value = require_string(operation, options, "value", "")
            if #value > max_bytes then
                raise(
                    "E_ARGUMENT_VALUE",
                    operation,
                    "options.value",
                    "string within declared max_bytes",
                    value
                )
            end
            return make_handle({
                height = require_quarter(operation, options, "height", true),
                id = require_id(operation, options),
                kind = "field",
                label = require_string(operation, options, "label", ""),
                max_bytes = max_bytes,
                value = value,
                width = require_quarter(operation, options, "width", true),
                x = require_quarter(operation, options, "x", false),
                y = require_quarter(operation, options, "y", false),
            })
        end

        -- @public ui.checkbox
        function methods.checkbox(options)
            local operation = "ui.checkbox"
            require_options(operation, options, {
                id = true, label = true, value = true, x = true, y = true,
            })
            local value = require_present(operation, options, "value")
            if type(value) ~= "boolean" then
                raise("E_ARGUMENT_TYPE", operation, "options.value", "boolean", value)
            end
            return make_handle({
                id = require_id(operation, options),
                kind = "checkbox",
                label = require_string(operation, options, "label"),
                value = value,
                x = require_quarter(operation, options, "x", false),
                y = require_quarter(operation, options, "y", false),
            })
        end

        -- @public ui.button
        function methods.button(options)
            local operation = "ui.button"
            require_options(operation, options, {
                height = true, id = true, text = true, width = true, x = true, y = true,
            })
            return make_handle({
                height = require_quarter(operation, options, "height", true),
                id = require_id(operation, options),
                kind = "button",
                text = require_string(operation, options, "text"),
                width = require_quarter(operation, options, "width", true),
                x = require_quarter(operation, options, "x", false),
                y = require_quarter(operation, options, "y", false),
            })
        end

        -- @public ui.inventory
        function methods.inventory(options)
            local operation = "ui.inventory"
            require_options(operation, options, {
                columns = true,
                list = true,
                location = true,
                rows = true,
                start = true,
                x = true,
                y = true,
            })
            local start = rawget(options, "start")
            if start == nil then
                start = 0
            end
            if not is_integer(start) or start < 0 or
                start > MAX_INVENTORY_START then
                raise(
                    "E_ARGUMENT_VALUE",
                    operation,
                    "options.start",
                    "integer from 0 through 32767",
                    start
                )
            end
            return make_handle({
                columns = require_inventory_dimension(
                    operation,
                    options,
                    "columns"
                ),
                kind = "inventory",
                list = require_list_name(operation, options),
                location = copy_inventory_location(operation, options),
                rows = require_inventory_dimension(operation, options, "rows"),
                start = start,
                x = require_quarter(operation, options, "x", false),
                y = require_quarter(operation, options, "y", false),
            })
        end

        -- @public ui.raw
        function methods.raw(options)
            local operation = "ui.raw"
            require_options(operation, options, {
                formspec = true, minimum_version = true,
            })
            if not allow_raw then
                raise(
                    "E_ARGUMENT_VALUE",
                    operation,
                    "options.formspec",
                    "screen definition with allow_raw=true",
                    options
                )
            end
            local formspec = require_present(operation, options, "formspec")
            if type(formspec) ~= "string" then
                raise("E_ARGUMENT_TYPE", operation, "options.formspec", "string", formspec)
            end
            if #formspec > MAX_RAW_BYTES then
                raise(
                    "E_ARGUMENT_VALUE",
                    operation,
                    "options.formspec",
                    "raw fragment at most 16384 bytes",
                    formspec
                )
            end
            local minimum_version = rawget(options, "minimum_version") or 1
            if type(minimum_version) ~= "number" or minimum_version % 1 ~= 0 or
                minimum_version < 1 or minimum_version > 10 then
                raise(
                    "E_ARGUMENT_VALUE",
                    operation,
                    "options.minimum_version",
                    "integer from 1 through 10",
                    minimum_version
                )
            end
            return make_handle({
                formspec = formspec,
                kind = "raw",
                minimum_version = minimum_version,
            })
        end

        local ui = setmetatable({}, {
            __index = methods,
            __metatable = "easier UI builder",
            __newindex = function(_, key, value)
                raise(
                    "E_READ_ONLY",
                    "assign",
                    "ui." .. tostring(key),
                    "read-only UI builder",
                    value
                )
            end,
        })

        return {
            inspect = function(handle)
                return records[handle]
            end,
            ui = ui,
        }
    end

    return view_factory
end
