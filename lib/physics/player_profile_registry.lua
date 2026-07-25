local DEFAULT_PROFILE_LIMIT = 256

return function(
    core,
    diagnostics,
    profile_definition,
    profile_runtime,
    read_only,
    options
)
    options = options or {}

    local profile_limit = options.profile_limit or DEFAULT_PROFILE_LIMIT
    local registry = {}
    local profiles_by_handle = setmetatable({}, { __mode = "k" })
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
                "mod.physics.players.profile",
                "caller",
                "active Luanti mod load",
                current_modname
            )
        end
        if current_modname ~= owner then
            raise(
                "E_CALLER_MISMATCH",
                owner,
                "mod.physics.players.profile",
                "caller",
                "bound owner as current loading mod",
                current_modname
            )
        end
    end

    local function raise_runtime_problem(owner, operation, runtime_problem)
        local code
        if runtime_problem.code == "argument" then
            code = "E_ARGUMENT_VALUE"
        elseif runtime_problem.code == "physics_limit" then
            code = "E_PHYSICS_LIMIT"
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

    local function public_token(owner, internal_token)
        local source = {}

        -- @public token.remove
        function source.remove()
            local removed, runtime_problem = internal_token.remove()
            if runtime_problem then
                raise_runtime_problem(owner, "token.remove", runtime_problem)
            end
            return removed
        end

        -- @public token.is_active
        function source.is_active()
            return internal_token.is_active()
        end

        return read_only.freeze(source, {
            consumer = owner,
            path = "physics_token",
        })
    end

    local function public_profile(owner, definition)
        local source = {}

        -- @public profile.apply
        function source.apply(player)
            local internal_token, runtime_problem = profile_runtime.apply(
                definition,
                player
            )
            if runtime_problem then
                raise_runtime_problem(owner, "profile.apply", runtime_problem)
            end
            return public_token(owner, internal_token)
        end

        local handle = read_only.freeze(source, {
            consumer = owner,
            path = "profile",
        })
        profiles_by_handle[handle] = {
            definition = definition,
            owner = owner,
        }
        return handle
    end

    local function create_service(owner)
        local state = {
            profile_count = 0,
        }
        local players_source = {}

        -- @public mod.physics.players.profile
        function players_source.profile(definition)
            require_current_owner(owner)
            if state.profile_count >= profile_limit then
                raise(
                    "E_REGISTRATION_LIMIT",
                    owner,
                    "mod.physics.players.profile",
                    "owner.profiles",
                    string.format(
                        "fewer than %d completed profiles",
                        profile_limit
                    ),
                    state.profile_count
                )
            end
            local owned = profile_definition.build(owner, definition)
            state.profile_count = state.profile_count + 1
            return public_profile(owner, owned)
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

    function registry.resolve(owner, handle)
        local record = profiles_by_handle[handle]
        if not record or record.owner ~= owner then
            return nil
        end
        return record.definition
    end

    return registry
end
