local MAX_CRATES_PER_OWNER = 128
local MAX_SHORT_NAME_BYTES = 64

return function(
    core,
    diagnostics,
    crate_definition,
    node_registry,
    screen_registry,
    crate_runtime
)
    local crate_registry = {}
    local services_by_owner = {}

    local function raise(code, consumer, path, expected, received)
        diagnostics.raise(code, {
            consumer = consumer,
            operation = "mod.crates.register",
            path = path,
            expected = expected,
            received = received,
        }, 4)
    end

    local function require_current_owner(owner)
        local current_modname = core.get_current_modname()
        if type(current_modname) ~= "string" or current_modname == "" then
            raise(
                "E_LOAD_TIME_REQUIRED",
                owner,
                "caller",
                "active Luanti mod load",
                current_modname
            )
        end
        if current_modname ~= owner then
            raise(
                "E_CALLER_MISMATCH",
                owner,
                "caller",
                "bound owner as current loading mod",
                current_modname
            )
        end
    end

    local function full_node_name(owner, short_name)
        if type(short_name) ~= "string" then
            raise(
                "E_ARGUMENT_TYPE",
                owner,
                "name",
                "lowercase short-name string",
                short_name
            )
        end
        if short_name == "" or #short_name > MAX_SHORT_NAME_BYTES or
            not string.match(short_name, "^[a-z0-9][a-z0-9_]*$") then
            raise(
                "E_ARGUMENT_VALUE",
                owner,
                "name",
                "1 to 64 byte lowercase short name",
                short_name
            )
        end
        return owner .. ":" .. short_name
    end

    function crate_registry.for_owner(owner)
        local existing = services_by_owner[owner]
        if existing then
            return existing
        end

        local claimed_names = {}
        local registered_count = 0
        local service = {}

        -- @public mod.crates.register
        function service.register(short_name, definition)
            require_current_owner(owner)
            local full_name = full_node_name(owner, short_name)
            if claimed_names[full_name] then
                raise(
                    "E_NAME_CONFLICT",
                    owner,
                    "name",
                    "unregistered owner-namespaced crate name",
                    short_name
                )
            end
            if registered_count >= MAX_CRATES_PER_OWNER then
                raise(
                    "E_REGISTRATION_LIMIT",
                    owner,
                    "crates",
                    "at most 128 successful crate registrations per owner",
                    registered_count
                )
            end

            local normalized = crate_definition.build(owner, definition)
            local runtime = crate_runtime.create({
                consumer = owner,
                definition = normalized,
                node_name = full_name,
            })
            local prepared_screen = screen_registry.prepare_crate(
                owner,
                short_name,
                runtime.screen_definition
            )
            local registered_name = node_registry.for_owner(owner).register(
                short_name,
                {
                    description = normalized.node.description,
                    groups = normalized.node.groups,
                    raw = runtime.callbacks,
                    tiles = normalized.node.tiles,
                }
            )
            local screen = prepared_screen.commit()
            runtime.bind_screen(screen)
            claimed_names[full_name] = true
            registered_count = registered_count + 1
            return registered_name
        end

        services_by_owner[owner] = service
        return service
    end

    return crate_registry
end
