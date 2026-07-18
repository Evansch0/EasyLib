local MAX_DESCRIPTION_BYTES = 4096
local MAX_GROUP_COUNT = 128
local MAX_GROUP_NAME_BYTES = 128
local MAX_GROUP_RATING = 32767
local MAX_TILE_BYTES = 4096
local MAX_TILE_COUNT = 6

local ALLOWED_FIELDS = {
    description = true,
    groups = true,
    raw = true,
    tiles = true,
}

return function(diagnostics, definition_copy)
    local node_definition = {}

    local function raise(code, consumer, operation, path, expected, received)
        diagnostics.raise(code, {
            consumer = consumer,
            operation = operation,
            path = path,
            expected = expected,
            received = received,
        }, 4)
    end

    local function validate_root(consumer, definition, operation)
        if type(definition) ~= "table" then
            raise(
                "E_ARGUMENT_TYPE",
                consumer,
                operation,
                "definition",
                "plain table",
                definition
            )
        end
        if getmetatable(definition) ~= nil then
            raise(
                "E_ARGUMENT_VALUE",
                consumer,
                operation,
                "definition",
                "table without metatable",
                definition
            )
        end

        for key in next, definition do
            if type(key) ~= "string" or not ALLOWED_FIELDS[key] then
                raise(
                    "E_ARGUMENT_VALUE",
                    consumer,
                    operation,
                    "definition[key]",
                    "description, tiles, groups, or raw",
                    key
                )
            end
        end
    end

    local function copy_description(consumer, definition, operation)
        local description = rawget(definition, "description")
        if type(description) ~= "string" then
            raise(
                "E_ARGUMENT_TYPE",
                consumer,
                operation,
                "definition.description",
                "string",
                description
            )
        end
        if description == "" or #description > MAX_DESCRIPTION_BYTES then
            raise(
                "E_ARGUMENT_VALUE",
                consumer,
                operation,
                "definition.description",
                "string from 1 through 4096 bytes",
                description
            )
        end
        return description
    end

    local function copy_tiles(consumer, definition, operation)
        local tiles = rawget(definition, "tiles")
        if type(tiles) ~= "table" then
            raise(
                "E_ARGUMENT_TYPE",
                consumer,
                operation,
                "definition.tiles",
                "dense array",
                tiles
            )
        end
        if getmetatable(tiles) ~= nil then
            raise(
                "E_ARGUMENT_VALUE",
                consumer,
                operation,
                "definition.tiles",
                "array without metatable",
                tiles
            )
        end

        local count = 0
        local maximum_index = 0
        for key in next, tiles do
            if type(key) ~= "number" or key < 1 or key % 1 ~= 0 then
                raise(
                    "E_ARGUMENT_VALUE",
                    consumer,
                    operation,
                    "definition.tiles",
                    "dense array with integer keys",
                    tiles
                )
            end
            count = count + 1
            if key > maximum_index then
                maximum_index = key
            end
        end
        if count < 1 or count > MAX_TILE_COUNT or maximum_index ~= count then
            raise(
                "E_ARGUMENT_VALUE",
                consumer,
                operation,
                "definition.tiles",
                "dense array of 1 through 6 tile strings",
                tiles
            )
        end

        local copy = {}
        for index = 1, count do
            local tile = rawget(tiles, index)
            local path = "definition.tiles[" .. index .. "]"
            if type(tile) ~= "string" then
                raise(
                    "E_ARGUMENT_TYPE",
                    consumer,
                    operation,
                    path,
                    "string",
                    tile
                )
            end
            if tile == "" or #tile > MAX_TILE_BYTES then
                raise(
                    "E_ARGUMENT_VALUE",
                    consumer,
                    operation,
                    path,
                    "string from 1 through 4096 bytes",
                    tile
                )
            end
            copy[index] = tile
        end
        return copy
    end

    local function copy_groups(consumer, definition, operation)
        local groups = rawget(definition, "groups")
        if groups == nil then
            return {}, 0
        end
        if type(groups) ~= "table" then
            raise(
                "E_ARGUMENT_TYPE",
                consumer,
                operation,
                "definition.groups",
                "plain string map",
                groups
            )
        end
        if getmetatable(groups) ~= nil then
            raise(
                "E_ARGUMENT_VALUE",
                consumer,
                operation,
                "definition.groups",
                "table without metatable",
                groups
            )
        end

        local keys = {}
        for key in next, groups do
            if type(key) ~= "string" or key == "" or
                #key > MAX_GROUP_NAME_BYTES or
                not string.match(key, "^[a-z0-9][a-z0-9_]*$") then
                raise(
                    "E_ARGUMENT_VALUE",
                    consumer,
                    operation,
                    "definition.groups[key]",
                    "1 to 128 byte lowercase group name",
                    key
                )
            end
            keys[#keys + 1] = key
        end
        if #keys > MAX_GROUP_COUNT then
            raise(
                "E_ARGUMENT_VALUE",
                consumer,
                operation,
                "definition.groups",
                "at most 128 group ratings",
                groups
            )
        end
        table.sort(keys)

        local copy = {}
        local copied_count = 0
        for _, key in ipairs(keys) do
            local rating = rawget(groups, key)
            if type(rating) ~= "number" then
                raise(
                    "E_ARGUMENT_TYPE",
                    consumer,
                    operation,
                    "definition.groups[value]",
                    "integer rating",
                    rating
                )
            end
            if rating ~= rating or rating == math.huge or rating == -math.huge or
                rating % 1 ~= 0 or math.abs(rating) > MAX_GROUP_RATING then
                raise(
                    "E_ARGUMENT_VALUE",
                    consumer,
                    operation,
                    "definition.groups[value]",
                    "integer from -32767 through 32767",
                    rating
                )
            end
            if rating ~= 0 then
                copy[key] = rating
                copied_count = copied_count + 1
            end
        end
        return copy, copied_count
    end

    local function copy_raw(consumer, definition, reserved_entries, operation)
        local raw = rawget(definition, "raw")
        if raw == nil then
            raw = {}
        elseif type(raw) ~= "table" then
            raise(
                "E_ARGUMENT_TYPE",
                consumer,
                operation,
                "definition.raw",
                "plain table",
                raw
            )
        end

        local copy, copy_problem = definition_copy.copy_root(raw, reserved_entries)
        if copy_problem then
            raise(
                "E_ARGUMENT_VALUE",
                consumer,
                operation,
                copy_problem.path,
                copy_problem.expected,
                copy_problem.received
            )
        end
        return copy
    end

    function node_definition.build(consumer, definition, operation)
        operation = operation or "mod.nodes.register"
        validate_root(consumer, definition, operation)
        local description = copy_description(consumer, definition, operation)
        local tiles = copy_tiles(consumer, definition, operation)
        local groups, group_count = copy_groups(
            consumer,
            definition,
            operation
        )
        local raw = copy_raw(
            consumer,
            definition,
            4 + #tiles + group_count,
            operation
        )

        local engine_definition = {
            description = description,
            groups = groups,
            tiles = tiles,
        }
        local raw_keys = {}
        for key in next, raw do
            raw_keys[#raw_keys + 1] = key
        end
        table.sort(raw_keys)
        for _, key in ipairs(raw_keys) do
            engine_definition[key] = rawget(raw, key)
        end
        return engine_definition
    end

    return node_definition
end
