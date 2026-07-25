local DEFAULT_VOLUME_LIMIT = 32

return function(
    core,
    diagnostics,
    volume_definition,
    volume_runtime,
    read_only,
    options
)
    options = options or {}

    local registry = {}
    local services_by_owner = {}
    local volume_limit = options.volume_limit or DEFAULT_VOLUME_LIMIT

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
                "mod.physics.players.volume",
                "caller",
                "active Luanti mod load",
                current_modname
            )
        end
        if current_modname ~= owner then
            raise(
                "E_CALLER_MISMATCH",
                owner,
                "mod.physics.players.volume",
                "caller",
                "bound owner as current loading mod",
                current_modname
            )
        end
    end

    local function raise_runtime_problem(owner, operation, runtime_problem)
        local code
        if runtime_problem.code == "physics_limit" then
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

    local function public_volume(owner, internal_volume)
        local source = {}

        -- @public volume.remove
        function source.remove()
            local removed, runtime_problem = internal_volume.remove()
            if runtime_problem then
                raise_runtime_problem(owner, "volume.remove", runtime_problem)
            end
            return removed
        end

        -- @public volume.is_active
        function source.is_active()
            return internal_volume.is_active()
        end

        return read_only.freeze(source, {
            consumer = owner,
            path = "player_volume",
        })
    end

    local function create_service(owner)
        local state = {
            volume_count = 0,
        }
        local players_source = {}

        -- @public mod.physics.players.volume
        function players_source.volume(definition)
            require_current_owner(owner)
            if state.volume_count >= volume_limit then
                raise(
                    "E_REGISTRATION_LIMIT",
                    owner,
                    "mod.physics.players.volume",
                    "owner.volumes",
                    string.format(
                        "fewer than %d completed player volumes",
                        volume_limit
                    ),
                    state.volume_count
                )
            end
            local owned = volume_definition.build(owner, definition)
            local internal_volume, runtime_problem = volume_runtime.register(
                owner,
                owned
            )
            if runtime_problem then
                raise_runtime_problem(
                    owner,
                    "mod.physics.players.volume",
                    runtime_problem
                )
            end
            state.volume_count = state.volume_count + 1
            return public_volume(owner, internal_volume)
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
