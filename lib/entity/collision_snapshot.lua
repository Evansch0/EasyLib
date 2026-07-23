local MAXIMUM_COLLISIONS = 64

return function(motion_vector)
    local collision_snapshot = {}

    function collision_snapshot.empty(fresh)
        return {
            collides = false,
            collisions = {},
            collisions_truncated = false,
            fresh = fresh == true,
            standing_on_object = false,
            touching_ground = false,
        }
    end

    local function copy_vector(value)
        local copy = motion_vector.copy_engine(value)
        if not copy then
            return nil, "expected_collision_vector"
        end
        return copy
    end

    local function copy_collision(value)
        if type(value) ~= "table" or getmetatable(value) ~= nil then
            return nil, "expected_collision"
        end

        local collision_type = rawget(value, "type")
        if collision_type ~= "node" and collision_type ~= "object" then
            return nil, "expected_collision_type"
        end

        local axis = rawget(value, "axis")
        if axis ~= "x" and axis ~= "y" and axis ~= "z" then
            return nil, "expected_collision_axis"
        end

        local old_velocity, old_problem = copy_vector(rawget(
            value,
            "old_velocity"
        ))
        if old_problem then
            return nil, old_problem
        end
        local new_velocity, new_problem = copy_vector(rawget(
            value,
            "new_velocity"
        ))
        if new_problem then
            return nil, new_problem
        end

        local copy = {
            axis = axis,
            new_velocity = new_velocity,
            old_velocity = old_velocity,
            type = collision_type,
        }

        local new_position_value = rawget(value, "new_pos")
        if new_position_value ~= nil then
            local new_position, position_problem = copy_vector(new_position_value)
            if position_problem then
                return nil, position_problem
            end
            copy.new_position = new_position
        end

        if collision_type == "node" then
            local node_position, node_problem = copy_vector(rawget(
                value,
                "node_pos"
            ))
            if node_problem then
                return nil, node_problem
            end
            copy.node_position = node_position
        end

        return copy
    end

    function collision_snapshot.copy(value)
        if type(value) ~= "table" or getmetatable(value) ~= nil then
            return nil, "expected_moveresult"
        end

        local touching_ground = rawget(value, "touching_ground")
        local collides = rawget(value, "collides")
        local standing_on_object = rawget(value, "standing_on_object")
        if type(touching_ground) ~= "boolean" or
            type(collides) ~= "boolean" or
            type(standing_on_object) ~= "boolean" then
            return nil, "expected_moveresult_booleans"
        end

        local collisions = rawget(value, "collisions")
        if type(collisions) ~= "table" or getmetatable(collisions) ~= nil then
            return nil, "expected_collision_array"
        end

        local copied_collisions = {}
        local found_gap = false
        local truncated = false
        for index = 1, MAXIMUM_COLLISIONS + 1 do
            local collision = rawget(collisions, index)
            if collision == nil then
                found_gap = true
            elseif found_gap then
                return nil, "expected_dense_collisions"
            elseif index > MAXIMUM_COLLISIONS then
                truncated = true
            else
                local copy, problem = copy_collision(collision)
                if problem then
                    return nil, problem
                end
                copied_collisions[index] = copy
            end
        end

        local copy = collision_snapshot.empty(true)
        copy.collides = collides
        copy.collisions = copied_collisions
        copy.collisions_truncated = truncated
        copy.standing_on_object = standing_on_object
        copy.touching_ground = touching_ground
        return copy
    end

    function collision_snapshot.merge(pending, movement)
        pending.collides = pending.collides or movement.collides
        pending.standing_on_object = pending.standing_on_object or
            movement.standing_on_object
        pending.touching_ground = pending.touching_ground or
            movement.touching_ground
        pending.collisions_truncated = pending.collisions_truncated or
            movement.collisions_truncated

        for _, collision in ipairs(movement.collisions) do
            if #pending.collisions >= MAXIMUM_COLLISIONS then
                pending.collisions_truncated = true
            else
                pending.collisions[#pending.collisions + 1] = collision
            end
        end
        return pending
    end

    return collision_snapshot
end
