local MAXIMUM_COORDINATE = 65536

local motion_vector = {}

local function coordinate_is_valid(value)
    return type(value) == "number" and
        value == value and
        value ~= math.huge and
        value ~= -math.huge and
        value >= -MAXIMUM_COORDINATE and
        value <= MAXIMUM_COORDINATE
end

local function copy_exact(value, require_plain)
    if type(value) ~= "table" or
        (require_plain and getmetatable(value) ~= nil) then
        return nil, "expected_plain_vector"
    end

    local key_count = 0
    for key in next, value do
        if key ~= "x" and key ~= "y" and key ~= "z" then
            return nil, "expected_exact_vector"
        end
        key_count = key_count + 1
    end
    if key_count ~= 3 then
        return nil, "expected_exact_vector"
    end

    local x = rawget(value, "x")
    local y = rawget(value, "y")
    local z = rawget(value, "z")
    if not coordinate_is_valid(x) or
        not coordinate_is_valid(y) or
        not coordinate_is_valid(z) then
        return nil, "expected_finite_bounded_coordinates"
    end

    return { x = x, y = y, z = z }
end

function motion_vector.copy(value)
    return copy_exact(value, true)
end

function motion_vector.copy_engine(value)
    return copy_exact(value, false)
end

function motion_vector.equal(left, right)
    if type(left) ~= "table" or type(right) ~= "table" then
        return false
    end
    return rawget(left, "x") == rawget(right, "x") and
        rawget(left, "y") == rawget(right, "y") and
        rawget(left, "z") == rawget(right, "z")
end

return motion_vector
