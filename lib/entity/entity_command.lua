local COMMAND_FIELDS = {
    acceleration = true,
    state = true,
    velocity = true,
}

return function(motion_vector)
    local entity_command = {}

    function entity_command.copy_shape(command)
        if command == nil then
            return {}
        end
        if type(command) ~= "table" or getmetatable(command) ~= nil then
            return nil
        end

        local field_count = 0
        for key in next, command do
            field_count = field_count + 1
            if field_count > 3 or type(key) ~= "string" or
                not COMMAND_FIELDS[key] then
                return nil
            end
        end

        local copy = {}
        local requested_state = rawget(command, "state")
        if requested_state ~= nil then
            if type(requested_state) ~= "string" then
                return nil
            end
            copy.state = requested_state
        end

        for _, field in ipairs({ "acceleration", "velocity" }) do
            local value = rawget(command, field)
            if value ~= nil then
                local copied_vector = motion_vector.copy(value)
                if not copied_vector then
                    return nil
                end
                copy[field] = copied_vector
            end
        end
        return copy
    end

    function entity_command.copy_for_states(command, states)
        local copy = entity_command.copy_shape(command)
        if not copy then
            return nil
        end
        if copy.state ~= nil and rawget(states, copy.state) == nil then
            return nil
        end
        return copy
    end

    return entity_command
end
