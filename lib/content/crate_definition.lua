local MAX_COLUMNS = 16
local MAX_LABEL_BYTES = 128
local MAX_ROWS = 8
local MAX_SLOTS = 128

local ALLOWED_FIELDS = {
    description = true,
    groups = true,
    inventory = true,
    label = true,
    tiles = true,
}

local function is_integer(value)
    return type(value) == "number" and value == value and
        value ~= math.huge and value ~= -math.huge and value % 1 == 0
end

return function(diagnostics, node_definition)
    local crate_definition = {}

    local function raise(code, consumer, path, expected, received)
        diagnostics.raise(code, {
            consumer = consumer,
            operation = "mod.crates.register",
            path = path,
            expected = expected,
            received = received,
        }, 4)
    end

    local function validate_root(consumer, definition)
        if type(definition) ~= "table" or getmetatable(definition) ~= nil then
            raise(
                "E_ARGUMENT_TYPE",
                consumer,
                "definition",
                "plain table",
                definition
            )
        end
        for key in next, definition do
            if type(key) ~= "string" or not ALLOWED_FIELDS[key] then
                raise(
                    "E_ARGUMENT_VALUE",
                    consumer,
                    "definition[key]",
                    "description, label, tiles, groups, or inventory",
                    key
                )
            end
        end
    end

    local function copy_label(consumer, definition)
        local label = rawget(definition, "label")
        if type(label) ~= "string" then
            raise(
                "E_ARGUMENT_TYPE",
                consumer,
                "definition.label",
                "string",
                label
            )
        end
        if #label < 1 or #label > MAX_LABEL_BYTES then
            raise(
                "E_ARGUMENT_VALUE",
                consumer,
                "definition.label",
                "string from 1 through 128 bytes",
                label
            )
        end
        return label
    end

    local function copy_inventory(consumer, definition)
        local inventory = rawget(definition, "inventory")
        if type(inventory) ~= "table" or getmetatable(inventory) ~= nil then
            raise(
                "E_ARGUMENT_TYPE",
                consumer,
                "definition.inventory",
                "plain table",
                inventory
            )
        end
        local count = 0
        for key in next, inventory do
            if key ~= "columns" and key ~= "rows" then
                raise(
                    "E_ARGUMENT_VALUE",
                    consumer,
                    "definition.inventory[key]",
                    "only columns and rows",
                    key
                )
            end
            count = count + 1
        end
        if count ~= 2 then
            raise(
                "E_ARGUMENT_VALUE",
                consumer,
                "definition.inventory",
                "exact columns and rows",
                inventory
            )
        end

        local columns = rawget(inventory, "columns")
        if not is_integer(columns) or columns < 1 or columns > MAX_COLUMNS then
            raise(
                "E_ARGUMENT_VALUE",
                consumer,
                "definition.inventory.columns",
                "integer from 1 through 16",
                columns
            )
        end
        local rows = rawget(inventory, "rows")
        if not is_integer(rows) or rows < 1 or rows > MAX_ROWS then
            raise(
                "E_ARGUMENT_VALUE",
                consumer,
                "definition.inventory.rows",
                "integer from 1 through 8",
                rows
            )
        end
        local slots = columns * rows
        if slots > MAX_SLOTS then
            raise(
                "E_ARGUMENT_VALUE",
                consumer,
                "definition.inventory",
                "at most 128 slots",
                inventory
            )
        end
        return {
            columns = columns,
            rows = rows,
            slots = slots,
        }
    end

    function crate_definition.build(consumer, definition)
        validate_root(consumer, definition)
        local node = node_definition.build(consumer, {
            description = rawget(definition, "description"),
            groups = rawget(definition, "groups"),
            tiles = rawget(definition, "tiles"),
        }, "mod.crates.register")
        return {
            inventory = copy_inventory(consumer, definition),
            label = copy_label(consumer, definition),
            node = node,
        }
    end

    return crate_definition
end
