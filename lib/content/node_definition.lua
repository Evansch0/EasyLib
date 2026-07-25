local MAX_TILE_BYTES = 4096
local MAX_TILE_COUNT = 6

local ALLOWED_FIELDS = {
    description = true,
    groups = true,
    raw = true,
    tiles = true,
}

return function(diagnostics, content_definition)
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

    function node_definition.build(consumer, definition, operation)
        operation = operation or "mod.nodes.register"
        content_definition.validate_root(
            consumer,
            definition,
            operation,
            ALLOWED_FIELDS,
            "description, tiles, groups, or raw"
        )
        local description = content_definition.copy_required_string(
            consumer,
            definition,
            operation,
            "description"
        )
        local tiles = copy_tiles(consumer, definition, operation)
        local groups, group_count = content_definition.copy_groups(
            consumer,
            definition,
            operation
        )
        local raw = content_definition.copy_raw(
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
        return content_definition.merge_raw(engine_definition, raw)
    end

    return node_definition
end
