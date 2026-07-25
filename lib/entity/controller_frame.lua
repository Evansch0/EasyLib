local MAXIMUM_COLLISIONS = 64
local MAXIMUM_ELAPSED_TIME = 3600
local MAXIMUM_STEP_TIME = 1

local FRAME_FIELDS = {
    acceleration = true,
    dropped_time = true,
    dtime = true,
    movement = true,
    position = true,
    state = true,
    state_elapsed = true,
    velocity = true,
}

local MOVEMENT_FIELDS = {
    collides = true,
    collisions = true,
    collisions_truncated = true,
    fresh = true,
    standing_on_object = true,
    touching_ground = true,
}

local COLLISION_FIELDS = {
    axis = true,
    new_position = true,
    new_velocity = true,
    node_position = true,
    old_velocity = true,
    type = true,
}

local function has_only_fields(value, allowed)
    for key in next, value do
        if type(key) ~= "string" or not allowed[key] then
            return false
        end
    end
    return true
end

local function finite_bounded_time(value, maximum)
    return type(value) == "number" and
        value == value and
        value ~= math.huge and
        value ~= -math.huge and
        value >= 0 and
        value <= maximum
end

local function state_name_is_valid(value)
    return type(value) == "string" and
        value ~= "" and
        #value <= 64 and
        string.match(value, "^[a-z0-9][a-z0-9_]*$") ~= nil
end

return function(motion_vector)
    local controller_frame = {}

    local function copy_optional_vector(value)
        if value == nil then
            return nil, true
        end
        local copy = motion_vector.copy(value)
        return copy, copy ~= nil
    end

    local function copy_collision(value)
        if type(value) ~= "table" or getmetatable(value) ~= nil or
            not has_only_fields(value, COLLISION_FIELDS) then
            return nil
        end

        local collision_type = rawget(value, "type")
        if collision_type ~= "node" and collision_type ~= "object" then
            return nil
        end
        local axis = rawget(value, "axis")
        if axis ~= "x" and axis ~= "y" and axis ~= "z" then
            return nil
        end

        local old_velocity = motion_vector.copy(rawget(
            value,
            "old_velocity"
        ))
        local new_velocity = motion_vector.copy(rawget(
            value,
            "new_velocity"
        ))
        if not old_velocity or not new_velocity then
            return nil
        end

        local new_position, new_position_valid = copy_optional_vector(rawget(
            value,
            "new_position"
        ))
        if not new_position_valid then
            return nil
        end

        local node_position = rawget(value, "node_position")
        if collision_type == "node" then
            node_position = motion_vector.copy(node_position)
            if not node_position then
                return nil
            end
        elseif node_position ~= nil then
            return nil
        end

        local copy = {
            axis = axis,
            new_velocity = new_velocity,
            old_velocity = old_velocity,
            type = collision_type,
        }
        if new_position then
            copy.new_position = new_position
        end
        if node_position then
            copy.node_position = node_position
        end
        return copy
    end

    local function copy_collisions(value)
        if type(value) ~= "table" or getmetatable(value) ~= nil then
            return nil
        end
        for key in next, value do
            if type(key) ~= "number" or key ~= math.floor(key) or
                key < 1 or key > MAXIMUM_COLLISIONS then
                return nil
            end
        end

        local copy = {}
        local found_gap = false
        for index = 1, MAXIMUM_COLLISIONS do
            local collision = rawget(value, index)
            if collision == nil then
                found_gap = true
            elseif found_gap then
                return nil
            else
                local copied_collision = copy_collision(collision)
                if not copied_collision then
                    return nil
                end
                copy[index] = copied_collision
            end
        end
        return copy
    end

    local function copy_movement(value)
        if type(value) ~= "table" or getmetatable(value) ~= nil or
            not has_only_fields(value, MOVEMENT_FIELDS) then
            return nil
        end
        for _, field in ipairs({
            "collides",
            "collisions_truncated",
            "fresh",
            "standing_on_object",
            "touching_ground",
        }) do
            if type(rawget(value, field)) ~= "boolean" then
                return nil
            end
        end

        local collisions = copy_collisions(rawget(value, "collisions"))
        if not collisions then
            return nil
        end
        return {
            collides = rawget(value, "collides"),
            collisions = collisions,
            collisions_truncated = rawget(value, "collisions_truncated"),
            fresh = rawget(value, "fresh"),
            standing_on_object = rawget(value, "standing_on_object"),
            touching_ground = rawget(value, "touching_ground"),
        }
    end

    function controller_frame.copy(value)
        if type(value) ~= "table" or getmetatable(value) ~= nil or
            not has_only_fields(value, FRAME_FIELDS) then
            return nil
        end
        if not finite_bounded_time(rawget(value, "dtime"), MAXIMUM_STEP_TIME) or
            not finite_bounded_time(
                rawget(value, "dropped_time"),
                MAXIMUM_ELAPSED_TIME
            ) or
            not finite_bounded_time(
                rawget(value, "state_elapsed"),
                MAXIMUM_ELAPSED_TIME
            ) or
            not state_name_is_valid(rawget(value, "state")) then
            return nil
        end

        local acceleration = motion_vector.copy(rawget(value, "acceleration"))
        local position = motion_vector.copy(rawget(value, "position"))
        local velocity = motion_vector.copy(rawget(value, "velocity"))
        local movement = copy_movement(rawget(value, "movement"))
        if not acceleration or not position or not velocity or not movement then
            return nil
        end

        return {
            acceleration = acceleration,
            dropped_time = rawget(value, "dropped_time"),
            dtime = rawget(value, "dtime"),
            movement = movement,
            position = position,
            state = rawget(value, "state"),
            state_elapsed = rawget(value, "state_elapsed"),
            velocity = velocity,
        }
    end

    return controller_frame
end
