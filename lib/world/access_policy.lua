local MAX_NODE_COORDINATE = 32767
local MAX_DISTANCE_SQUARED = 36
local MIN_NODE_COORDINATE = -32768

local function is_finite(value)
    return type(value) == "number" and value == value and
        value ~= math.huge and value ~= -math.huge
end

local function is_node_position(position)
    if type(position) ~= "table" or getmetatable(position) ~= nil then
        return false
    end
    local count = 0
    for key, value in next, position do
        if key ~= "x" and key ~= "y" and key ~= "z" then
            return false
        end
        if not is_finite(value) or value % 1 ~= 0 or
            value < MIN_NODE_COORDINATE or value > MAX_NODE_COORDINATE then
            return false
        end
        count = count + 1
    end
    return count == 3 and position.x ~= nil and
        position.y ~= nil and position.z ~= nil
end

local function live_player(core, player)
    local player_type = type(player)
    if player_type ~= "table" and player_type ~= "userdata" then
        return nil
    end
    local accessed, is_player, get_name, get_position = pcall(function()
        return player.is_player, player.get_player_name, player.get_pos
    end)
    if not accessed or type(is_player) ~= "function" or
        type(get_name) ~= "function" or type(get_position) ~= "function" then
        return nil
    end
    local checked, player_result = pcall(is_player, player)
    local named, name = pcall(get_name, player)
    local positioned, position = pcall(get_position, player)
    if not checked or player_result ~= true or not named or
        type(name) ~= "string" or name == "" or not positioned or
        type(position) ~= "table" then
        return nil
    end
    local found, current = pcall(core.get_player_by_name, name)
    if not found or current ~= player then
        return nil
    end
    for _, key in ipairs({ "x", "y", "z" }) do
        if not is_finite(position[key]) then
            return nil
        end
    end
    return name, position
end

return function(core)
    local policy = {}

    local function current_identity(position, player, node_name)
        if not is_node_position(position) then
            return nil, "position"
        end
        local read, node = pcall(core.get_node, position)
        if not read or type(node) ~= "table" or node.name ~= node_name then
            return nil, "node"
        end

        local player_name, player_position = live_player(core, player)
        if not player_name then
            return nil, "player"
        end

        local delta_x = player_position.x - position.x
        local delta_y = player_position.y - position.y
        local delta_z = player_position.z - position.z
        local distance_squared = delta_x * delta_x + delta_y * delta_y +
            delta_z * delta_z
        if not is_finite(distance_squared) or
            distance_squared > MAX_DISTANCE_SQUARED then
            return nil, "distance"
        end

        return player_name
    end

    local function protection_allows(position, player_name)
        local checked, protected = pcall(
            core.is_protected,
            position,
            player_name
        )
        if not checked or type(protected) ~= "boolean" then
            return nil, "protection"
        end
        if protected then
            pcall(core.record_protection_violation, position, player_name)
            return nil, "protected"
        end
        return true
    end

    function policy.identify(position, player, node_name)
        local player_name, denial = current_identity(
            position,
            player,
            node_name
        )
        if not player_name then
            return nil, denial
        end
        local allowed, protection_denial = protection_allows(
            position,
            player_name
        )
        if not allowed then
            return nil, protection_denial
        end
        return player_name
    end

    function policy.authorize(position, player, node_name, owner)
        local player_name, denial = current_identity(
            position,
            player,
            node_name
        )
        if not player_name then
            return nil, denial
        end
        if type(owner) ~= "string" or owner == "" or
            owner ~= player_name then
            return nil, "owner"
        end
        local allowed, protection_denial = protection_allows(
            position,
            player_name
        )
        if not allowed then
            return nil, protection_denial
        end
        return player_name
    end

    return policy
end
