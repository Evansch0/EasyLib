local VALID_CODES = {
    E_ARGUMENT_TYPE = true,
    E_ARGUMENT_VALUE = true,
    E_CALLER_MISMATCH = true,
    E_CLIENT_UNSUPPORTED = true,
    E_DUPLICATE_CAPABILITY = true,
    E_LOAD_TIME_REQUIRED = true,
    E_ENGINE_REGISTRATION = true,
    E_ENTITY_RUNTIME = true,
    E_ENTITY_SPAWN = true,
    E_HUD_DISPLAY = true,
    E_HUD_UPDATE = true,
    E_NAME_CONFLICT = true,
    E_OWNER_CONFLICT = true,
    E_PHYSICS_LIMIT = true,
    E_PHYSICS_UPDATE = true,
    E_PLAYER_CONTROL_RUNTIME = true,
    E_PLAYER_VOLUME_RUNTIME = true,
    E_READ_ONLY = true,
    E_RECIPE_CONFLICT = true,
    E_REGISTRATION_LIMIT = true,
    E_SCREEN_CONFLICT = true,
    E_SCREEN_LIMIT = true,
    E_SESSION_LIMIT = true,
    E_STATUS_LIMIT = true,
    E_UI_DISPLAY = true,
    E_UI_RENDER = true,
    E_UNSUPPORTED_CAPABILITY = true,
}

local function safe_context_value(value, fallback)
    if type(value) == "string" and value ~= "" then
        return value
    end
    return fallback
end

return function()
    local diagnostics = {}

    function diagnostics.format(code, details)
        if not VALID_CODES[code] then
            error("unknown diagnostic code: " .. tostring(code), 2)
        end

        details = details or {}
        local consumer = safe_context_value(details.consumer, "<unknown>")
        local operation = safe_context_value(details.operation, "<unknown>")
        local path = safe_context_value(details.path, "<unknown>")
        local expected = safe_context_value(details.expected, "<unspecified>")
        local received_type = type(details.received)

        return string.format(
            "[easier %s] consumer=%s operation=%s path=%s expected=%s received=%s",
            code,
            consumer,
            operation,
            path,
            expected,
            received_type
        )
    end

    function diagnostics.raise(code, details, stack_level)
        error(diagnostics.format(code, details), stack_level or 3)
    end

    return diagnostics
end
