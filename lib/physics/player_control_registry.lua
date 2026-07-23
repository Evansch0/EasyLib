local DEFAULT_CONTROL_LIMIT = 256

return function(
    core,
    diagnostics,
    control_definition,
    control_runtime,
    read_only,
    options
)
    options = options or {}

    local control_limit = options.control_limit or DEFAULT_CONTROL_LIMIT
    local registry = {}
    local services_by_owner = {}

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
                "mod.physics.players.control",
                "caller",
                "active Luanti mod load",
                current_modname
            )
        end
        if current_modname ~= owner then
            raise(
                "E_CALLER_MISMATCH",
                owner,
                "mod.physics.players.control",
                "caller",
                "bound owner as current loading mod",
                current_modname
            )
        end
    end

    local function raise_runtime_problem(owner, operation, runtime_problem)
        local code
        if runtime_problem.code == "argument" or
            runtime_problem.code == "control_duplicate" then
            code = "E_ARGUMENT_VALUE"
        elseif runtime_problem.code == "physics_limit" then
            code = "E_PHYSICS_LIMIT"
        elseif runtime_problem.code == "unsupported" then
            code = "E_UNSUPPORTED_CAPABILITY"
        elseif runtime_problem.code == "engine_registration" then
            code = "E_ENGINE_REGISTRATION"
        else
            code = "E_PHYSICS_UPDATE"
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

    local function public_control(owner, internal_control)
        local source = {}

        -- @public control.remove
        function source.remove()
            local removed, runtime_problem = internal_control.remove()
            if runtime_problem then
                raise_runtime_problem(owner, "control.remove", runtime_problem)
            end
            return removed
        end

        -- @public control.is_active
        function source.is_active()
            return internal_control.is_active()
        end

        return read_only.freeze(source, {
            consumer = owner,
            path = "player_control",
        })
    end

    local function public_controller(owner, definition)
        local source = {}

        -- @public controller.attach
        function source.attach(player)
            local internal_control, runtime_problem = control_runtime.attach(
                owner,
                definition,
                player
            )
            if runtime_problem then
                raise_runtime_problem(owner, "controller.attach", runtime_problem)
            end
            return public_control(owner, internal_control)
        end

        return read_only.freeze(source, {
            consumer = owner,
            path = "player_controller",
        })
    end

    local function create_service(owner)
        local state = {
            control_count = 0,
        }
        local players_source = {}

        -- @public mod.physics.players.control
        function players_source.control(definition)
            require_current_owner(owner)
            if state.control_count >= control_limit then
                raise(
                    "E_REGISTRATION_LIMIT",
                    owner,
                    "mod.physics.players.control",
                    "owner.controls",
                    string.format(
                        "fewer than %d completed control definitions",
                        control_limit
                    ),
                    state.control_count
                )
            end
            local owned = control_definition.build(owner, definition)
            local started, runtime_problem = control_runtime.start()
            if runtime_problem then
                raise_runtime_problem(
                    owner,
                    "mod.physics.players.control",
                    runtime_problem
                )
            end
            if not started then
                raise(
                    "E_PHYSICS_UPDATE",
                    owner,
                    "mod.physics.players.control",
                    "runtime",
                    "installed player-control runtime",
                    started
                )
            end
            state.control_count = state.control_count + 1
            return public_controller(owner, owned)
        end

        return { players = players_source }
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
