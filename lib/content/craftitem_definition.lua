local MAX_IMAGE_BYTES = 4096
local MAX_STACK_SIZE = 65535

local ALLOWED_FIELDS = {
    description = true,
    groups = true,
    inventory_image = true,
    raw = true,
    stack_max = true,
}

local ADDITIONAL_RESERVED_RAW_FIELDS = {
    inventory_image = true,
    stack_max = true,
}

return function(diagnostics, content_definition)
    local craftitem_definition = {}

    local function raise(code, consumer, path, expected, received)
        diagnostics.raise(code, {
            consumer = consumer,
            operation = "mod.items.craftitem",
            path = path,
            expected = expected,
            received = received,
        }, 4)
    end

    local function copy_stack_max(consumer, definition)
        local stack_max = rawget(definition, "stack_max")
        if stack_max == nil then
            return nil
        end
        if type(stack_max) ~= "number" then
            raise(
                "E_ARGUMENT_TYPE",
                consumer,
                "definition.stack_max",
                "integer",
                stack_max
            )
        end
        if stack_max ~= stack_max or stack_max == math.huge or
            stack_max == -math.huge or stack_max % 1 ~= 0 or
            stack_max < 1 or stack_max > MAX_STACK_SIZE then
            raise(
                "E_ARGUMENT_VALUE",
                consumer,
                "definition.stack_max",
                "integer from 1 through 65535",
                stack_max
            )
        end
        return stack_max
    end

    function craftitem_definition.build(consumer, definition)
        local operation = "mod.items.craftitem"
        content_definition.validate_root(
            consumer,
            definition,
            operation,
            ALLOWED_FIELDS,
            "description, inventory_image, groups, stack_max, or raw"
        )
        local description = content_definition.copy_required_string(
            consumer,
            definition,
            operation,
            "description"
        )
        local inventory_image = content_definition.copy_required_string(
            consumer,
            definition,
            operation,
            "inventory_image",
            MAX_IMAGE_BYTES
        )
        local groups, group_count = content_definition.copy_groups(
            consumer,
            definition,
            operation
        )
        local stack_max = copy_stack_max(consumer, definition)
        local raw = content_definition.copy_raw(
            consumer,
            definition,
            4 + group_count + (stack_max and 1 or 0),
            operation,
            ADDITIONAL_RESERVED_RAW_FIELDS
        )

        local engine_definition = {
            description = description,
            groups = groups,
            inventory_image = inventory_image,
        }
        if stack_max then
            engine_definition.stack_max = stack_max
        end
        return content_definition.merge_raw(engine_definition, raw)
    end

    return craftitem_definition
end
