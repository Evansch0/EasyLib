local DEFAULT_STATUS_LIMIT = 256
local MAX_TEXT_BYTES = 1024

return function(
    core,
    diagnostics,
    status_definition,
    status_runtime,
    read_only,
    options
)
    options = options or {}

    local indicators_by_handle = setmetatable({}, { __mode = "kv" })
    local handles_by_indicator = setmetatable({}, { __mode = "kv" })
    local registry = {}
    local services_by_owner = {}
    local status_limit = options.status_limit or DEFAULT_STATUS_LIMIT

    local function raise(code, owner, operation, path, expected, received)
        diagnostics.raise(code, {
            consumer = owner,
            operation = operation,
            path = path,
            expected = expected,
            received = received,
        }, 5)
    end

    local function require_current_owner(owner)
        local current_modname = core.get_current_modname()
        if type(current_modname) ~= "string" or current_modname == "" then
            raise(
                "E_LOAD_TIME_REQUIRED",
                owner,
                "mod.ui.status",
                "caller",
                "active Luanti mod load",
                current_modname
            )
        end
        if current_modname ~= owner then
            raise(
                "E_CALLER_MISMATCH",
                owner,
                "mod.ui.status",
                "caller",
                "bound owner as current loading mod",
                current_modname
            )
        end
    end

    local function validated_text(owner, operation, text)
        if type(text) ~= "string" then
            raise(
                "E_ARGUMENT_TYPE",
                owner,
                operation,
                "text",
                "string of at most 1024 bytes",
                text
            )
        end
        if #text > MAX_TEXT_BYTES then
            raise(
                "E_ARGUMENT_VALUE",
                owner,
                operation,
                "text",
                "string of at most 1024 bytes",
                text
            )
        end
        return text
    end

    local function raise_runtime_problem(owner, operation, runtime_problem)
        local code
        if runtime_problem.code == "argument" then
            code = "E_ARGUMENT_VALUE"
        elseif runtime_problem.code == "status_limit" then
            code = "E_STATUS_LIMIT"
        elseif runtime_problem.code == "hud_display" then
            code = "E_HUD_DISPLAY"
        else
            code = "E_HUD_UPDATE"
        end
        raise(
            code,
            owner,
            operation,
            runtime_problem.path,
            runtime_problem.expected,
            runtime_problem
        )
    end

    local function public_indicator(owner, indicator)
        local existing = handles_by_indicator[indicator]
        if existing then
            return existing
        end
        local source = {}

        -- @public indicator.set
        function source.set(text)
            local validated = validated_text(owner, "indicator.set", text)
            local changed, runtime_problem = indicator.set(validated)
            if runtime_problem then
                raise_runtime_problem(owner, "indicator.set", runtime_problem)
            end
            return changed
        end

        -- @public indicator.remove
        function source.remove()
            local removed, runtime_problem = indicator.remove()
            if runtime_problem then
                raise_runtime_problem(
                    owner,
                    "indicator.remove",
                    runtime_problem
                )
            end
            return removed
        end

        -- @public indicator.is_active
        function source.is_active()
            return indicator.is_active()
        end

        local handle = read_only.freeze(source, {
            consumer = owner,
            path = "status_indicator",
        })
        handles_by_indicator[indicator] = handle
        indicators_by_handle[handle] = indicator
        return handle
    end

    local function public_status(owner, status)
        local source = {}

        -- @public status.show
        function source.show(player, text)
            local validated = validated_text(owner, "status.show", text)
            local indicator, _, runtime_problem = status_runtime.show(
                status,
                player,
                validated
            )
            if runtime_problem then
                raise_runtime_problem(owner, "status.show", runtime_problem)
            end
            return public_indicator(owner, indicator)
        end

        return read_only.freeze(source, {
            consumer = owner,
            path = "status",
        })
    end

    local function create_service(owner)
        local state = {
            status_count = 0,
        }
        local service = {}

        -- @public mod.ui.status
        function service.status(definition)
            require_current_owner(owner)
            if state.status_count >= status_limit then
                raise(
                    "E_STATUS_LIMIT",
                    owner,
                    "mod.ui.status",
                    "owner.statuses",
                    string.format(
                        "fewer than %d completed status definitions",
                        status_limit
                    ),
                    state.status_count
                )
            end
            local style = status_definition.build(owner, definition)
            local status, runtime_problem = status_runtime.define(owner, style)
            if runtime_problem then
                raise_runtime_problem(
                    owner,
                    "mod.ui.status",
                    runtime_problem
                )
            end
            state.status_count = state.status_count + 1
            return public_status(owner, status)
        end

        return service
    end

    function registry.for_owner(owner)
        local existing = services_by_owner[owner]
        if existing then
            return existing
        end
        local service = create_service(owner)
        services_by_owner[owner] = service
        return service
    end

    return registry
end
