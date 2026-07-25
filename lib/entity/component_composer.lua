return function(controller_frame, entity_command)
    local component_composer = {}

    function component_composer.create(definitions)
        local steps = {}
        for index, definition in ipairs(definitions) do
            steps[index] = definition.step
        end

        return function(frame)
            local aggregate = {}
            for _, step in ipairs(steps) do
                local isolated_frame = controller_frame.copy(frame)
                if not isolated_frame then
                    return false
                end

                local copied_command = entity_command.copy_shape(
                    step(isolated_frame)
                )
                if not copied_command then
                    return false
                end
                for _, field in ipairs({
                    "acceleration",
                    "state",
                    "velocity",
                }) do
                    if copied_command[field] ~= nil then
                        aggregate[field] = copied_command[field]
                    end
                end
            end
            return aggregate
        end
    end

    return component_composer
end
