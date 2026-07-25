return function(diagnostics)
    local component_definition = {}

    local function raise(code, owner, path, expected, received)
        diagnostics.raise(code, {
            consumer = owner,
            operation = "mod.entities.component",
            path = path,
            expected = expected,
            received = received,
        }, 4)
    end

    function component_definition.build(owner, definition)
        if type(definition) ~= "table" then
            raise(
                "E_ARGUMENT_TYPE",
                owner,
                "definition",
                "plain exact entity component definition",
                definition
            )
        end
        if getmetatable(definition) ~= nil then
            raise(
                "E_ARGUMENT_VALUE",
                owner,
                "definition",
                "table without metatable",
                definition
            )
        end
        for key in next, definition do
            if key ~= "step" then
                raise(
                    "E_ARGUMENT_VALUE",
                    owner,
                    "definition[key]",
                    "step",
                    key
                )
            end
        end

        local step = rawget(definition, "step")
        if type(step) ~= "function" then
            raise(
                "E_ARGUMENT_TYPE",
                owner,
                "definition.step",
                "component step function",
                step
            )
        end
        return { step = step }
    end

    return component_definition
end
