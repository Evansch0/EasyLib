return function(diagnostics)
    local player_control_definition = {}

    local function raise(code, owner, path, expected, received)
        diagnostics.raise(code, {
            consumer = owner,
            operation = "mod.physics.players.control",
            path = path,
            expected = expected,
            received = received,
        }, 5)
    end

    function player_control_definition.build(owner, definition)
        if type(definition) ~= "table" then
            raise(
                "E_ARGUMENT_TYPE",
                owner,
                "definition",
                "plain exact player control table",
                definition
            )
        end
        if getmetatable(definition) ~= nil then
            raise(
                "E_ARGUMENT_VALUE",
                owner,
                "definition",
                "plain exact player control table without metatable",
                definition
            )
        end
        for key, value in next, definition do
            if key ~= "step" then
                raise(
                    "E_ARGUMENT_VALUE",
                    owner,
                    "definition[unknown]",
                    "step as the only field",
                    value
                )
            end
        end
        local step = rawget(definition, "step")
        if type(step) ~= "function" then
            raise(
                "E_ARGUMENT_TYPE",
                owner,
                "definition.step",
                "handler function",
                step
            )
        end
        return { step = step }
    end

    return player_control_definition
end
