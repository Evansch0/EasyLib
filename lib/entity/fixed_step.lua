local MAXIMUM_ELAPSED_TIME = 3600
local MINIMUM_INTERVAL = 1 / 120
local MAXIMUM_INTERVAL = 1
local MAXIMUM_SUBSTEPS = 8
local QUOTIENT_TOLERANCE = 1e-9

local fixed_step = {}

local function number_is_finite(value)
    return type(value) == "number" and
        value == value and
        value ~= math.huge and
        value ~= -math.huge
end

local function configuration_is_valid(configuration)
    if type(configuration) ~= "table" or
        getmetatable(configuration) ~= nil then
        return false
    end

    local field_count = 0
    for key in next, configuration do
        if key ~= "interval" and key ~= "max_substeps" then
            return false
        end
        field_count = field_count + 1
    end
    if field_count ~= 2 then
        return false
    end

    local interval = rawget(configuration, "interval")
    local max_substeps = rawget(configuration, "max_substeps")
    return number_is_finite(interval) and
        interval >= MINIMUM_INTERVAL and
        interval <= MAXIMUM_INTERVAL and
        number_is_finite(max_substeps) and
        max_substeps == math.floor(max_substeps) and
        max_substeps >= 1 and
        max_substeps <= MAXIMUM_SUBSTEPS
end

function fixed_step.calculate(configuration, accumulator, dtime)
    if not configuration_is_valid(configuration) then
        return nil
    end

    local interval = rawget(configuration, "interval")
    if not number_is_finite(accumulator) or accumulator < 0 or
        accumulator >= interval or not number_is_finite(dtime) or dtime < 0 then
        return nil
    end

    local accepted_time = math.min(dtime, MAXIMUM_ELAPSED_TIME)
    local overflow_time = dtime - accepted_time
    local total_time = accumulator + accepted_time
    local quotient = total_time / interval
    local complete_intervals = math.floor(quotient)
    local nearest_interval = math.floor(quotient + 0.5)
    if math.abs(quotient - nearest_interval) <= QUOTIENT_TOLERANCE then
        complete_intervals = nearest_interval
    end

    local remainder = total_time - complete_intervals * interval
    if remainder < 0 then
        remainder = 0
    elseif remainder >= interval then
        complete_intervals = complete_intervals + 1
        remainder = 0
    end

    local max_substeps = rawget(configuration, "max_substeps")
    local substeps = math.min(complete_intervals, max_substeps)
    local dropped_time = overflow_time +
        (complete_intervals - substeps) * interval
    return {
        dropped_time = math.min(MAXIMUM_ELAPSED_TIME, dropped_time),
        remainder = remainder,
        substeps = substeps,
    }
end

return fixed_step
