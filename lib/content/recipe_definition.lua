local MAX_COUNT = 65535
local MAX_GROUPS_PER_SELECTOR = 16
local MAX_GROUP_NAME_BYTES = 64
local MAX_INGREDIENTS = 64
local MAX_ITEM_REFERENCE_BYTES = 256
local MAX_SHORT_NAME_BYTES = 64

local ALLOWED_FIELDS = {
    count = true,
    ingredients = true,
    output = true,
}

return function(diagnostics)
    local recipe_definition = {}

    local function raise(code, consumer, path, expected, received)
        diagnostics.raise(code, {
            consumer = consumer,
            operation = "mod.items.shapeless",
            path = path,
            expected = expected,
            received = received,
        }, 4)
    end

    local function is_short_name(value)
        return #value >= 1 and #value <= MAX_SHORT_NAME_BYTES and
            string.match(value, "^[a-z0-9][a-z0-9_]*$") ~= nil
    end

    local function validate_root(consumer, definition)
        if type(definition) ~= "table" then
            raise(
                "E_ARGUMENT_TYPE",
                consumer,
                "definition",
                "plain table",
                definition
            )
        end
        if getmetatable(definition) ~= nil then
            raise(
                "E_ARGUMENT_VALUE",
                consumer,
                "definition",
                "plain table without metatable",
                definition
            )
        end
        for key, value in next, definition do
            if type(key) ~= "string" or not ALLOWED_FIELDS[key] then
                local path = type(key) == "string" and
                    "definition." .. key or "definition[unknown]"
                raise(
                    "E_ARGUMENT_VALUE",
                    consumer,
                    path,
                    "output, count, or ingredients",
                    value
                )
            end
        end
    end

    local function normalize_output(consumer, owner, output)
        if type(output) ~= "string" then
            raise(
                "E_ARGUMENT_TYPE",
                consumer,
                "definition.output",
                "owner item name string",
                output
            )
        end
        if is_short_name(output) then
            return owner .. ":" .. output
        end

        local owner_prefix = owner .. ":"
        local suffix = string.sub(output, #owner_prefix + 1)
        if string.sub(output, 1, #owner_prefix) ~= owner_prefix or
            not is_short_name(suffix) then
            raise(
                "E_ARGUMENT_VALUE",
                consumer,
                "definition.output",
                "1 to 64 byte owner short name or exact owner full name",
                output
            )
        end
        return output
    end

    local function copy_count(consumer, definition)
        local count = rawget(definition, "count")
        if count == nil then
            return 1
        end
        if type(count) ~= "number" then
            raise(
                "E_ARGUMENT_TYPE",
                consumer,
                "definition.count",
                "integer",
                count
            )
        end
        if count ~= count or count == math.huge or count == -math.huge or
            count % 1 ~= 0 or count < 1 or count > MAX_COUNT then
            raise(
                "E_ARGUMENT_VALUE",
                consumer,
                "definition.count",
                "integer from 1 through 65535",
                count
            )
        end
        return count
    end

    local function normalize_group(consumer, value, path)
        local group_list = string.sub(value, 7)
        if group_list == "" or string.sub(group_list, 1, 1) == "," or
            string.sub(group_list, -1) == "," or
            string.find(group_list, ",,", 1, true) then
            raise(
                "E_ARGUMENT_VALUE",
                consumer,
                path,
                "group:name[,name] selector",
                value
            )
        end

        local groups = {}
        local seen = {}
        for group_name in string.gmatch(group_list, "[^,]+") do
            if #group_name > MAX_GROUP_NAME_BYTES or
                not string.match(group_name, "^[a-z0-9][a-z0-9_]*$") then
                raise(
                    "E_ARGUMENT_VALUE",
                    consumer,
                    path,
                    "lowercase group names of at most 64 bytes",
                    value
                )
            end
            if seen[group_name] then
                raise(
                    "E_ARGUMENT_VALUE",
                    consumer,
                    path,
                    "unique group names",
                    value
                )
            end
            groups[#groups + 1] = group_name
            seen[group_name] = true
            if #groups > MAX_GROUPS_PER_SELECTOR then
                raise(
                    "E_ARGUMENT_VALUE",
                    consumer,
                    path,
                    "at most 16 group names",
                    value
                )
            end
        end

        table.sort(groups)
        return "group:" .. table.concat(groups, ",")
    end

    local function normalize_item_reference(consumer, owner, value, path)
        if type(value) ~= "string" then
            raise(
                "E_ARGUMENT_TYPE",
                consumer,
                path,
                "item or group reference string",
                value
            )
        end
        if string.sub(value, 1, 6) == "group:" then
            return normalize_group(consumer, value, path), false
        end
        if is_short_name(value) then
            return owner .. ":" .. value, true
        end
        if #value > MAX_ITEM_REFERENCE_BYTES or
            not string.match(
                value,
                "^[a-z0-9_]+:[a-z0-9][a-z0-9_]*$"
            ) then
            raise(
                "E_ARGUMENT_VALUE",
                consumer,
                path,
                "known lowercase short or full item name",
                value
            )
        end
        return value, true
    end

    local function copy_ingredients(consumer, owner, definition)
        local ingredients = rawget(definition, "ingredients")
        if type(ingredients) ~= "table" then
            raise(
                "E_ARGUMENT_TYPE",
                consumer,
                "definition.ingredients",
                "plain dense array",
                ingredients
            )
        end
        if getmetatable(ingredients) ~= nil then
            raise(
                "E_ARGUMENT_VALUE",
                consumer,
                "definition.ingredients",
                "plain dense array without metatable",
                ingredients
            )
        end

        local count = 0
        local maximum_index = 0
        for key in next, ingredients do
            if type(key) ~= "number" or key < 1 or key % 1 ~= 0 then
                raise(
                    "E_ARGUMENT_VALUE",
                    consumer,
                    "definition.ingredients",
                    "dense array with integer keys",
                    ingredients
                )
            end
            count = count + 1
            if key > maximum_index then
                maximum_index = key
            end
        end
        if count ~= maximum_index or count < 1 or count > MAX_INGREDIENTS then
            raise(
                "E_ARGUMENT_VALUE",
                consumer,
                "definition.ingredients",
                "dense array of 1 through 64 references",
                ingredients
            )
        end

        local copied = {}
        local exact_references = {}
        for index = 1, count do
            local path = "definition.ingredients[" .. index .. "]"
            local normalized, is_exact = normalize_item_reference(
                consumer,
                owner,
                rawget(ingredients, index),
                path
            )
            copied[index] = normalized
            if is_exact then
                exact_references[#exact_references + 1] = {
                    name = normalized,
                    path = path,
                }
            end
        end
        table.sort(copied)
        return copied, exact_references
    end

    function recipe_definition.build(consumer, definition)
        validate_root(consumer, definition)
        local output_name = normalize_output(
            consumer,
            consumer,
            rawget(definition, "output")
        )
        local count = copy_count(consumer, definition)
        local ingredients, ingredient_references = copy_ingredients(
            consumer,
            consumer,
            definition
        )
        local exact_references = {
            {
                name = output_name,
                path = "definition.output",
            },
        }
        for index = 1, #ingredient_references do
            exact_references[#exact_references + 1] =
                ingredient_references[index]
        end

        local output_itemstring = output_name
        if count ~= 1 then
            output_itemstring = output_name .. " " .. count
        end
        local claim_key = table.concat({
            output_name,
            tostring(count),
            table.concat(ingredients, "\1"),
        }, "\2")

        return {
            claim_key = claim_key,
            engine_definition = {
                output = output_itemstring,
                recipe = ingredients,
                type = "shapeless",
            },
            exact_references = exact_references,
            output_name = output_name,
        }
    end

    return recipe_definition
end
