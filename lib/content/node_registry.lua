local MAX_NODES_PER_OWNER = 4096
local MAX_SHORT_NAME_BYTES = 64

return function(core, diagnostics, node_definition)
    local node_registry = {}
    local services_by_owner = {}

    local function raise(code, consumer, path, expected, received)
        diagnostics.raise(code, {
            consumer = consumer,
            operation = "mod.nodes.register",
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

    local function raw_name_exists(full_name)
        return rawget(core.registered_aliases, full_name) ~= nil or
            rawget(core.registered_items, full_name) ~= nil or
            rawget(core.registered_nodes, full_name) ~= nil
    end

    local function attempted_identity_is_complete(full_name, engine_definition)
        return rawget(core.registered_items, full_name) == engine_definition and
            rawget(core.registered_nodes, full_name) == engine_definition
    end

    local function try_exact_cleanup(full_name, engine_definition)
        if attempted_identity_is_complete(full_name, engine_definition) then
            pcall(core.unregister_item, full_name)
        end
    end

    function node_registry.for_owner(owner)
        local existing = services_by_owner[owner]
        if existing then
            return existing
        end

        local claimed_names = {}
        local registered_count = 0
        local service = {}

        -- @public mod.nodes.register
        function service.register(short_name, definition)
            require_current_owner(owner)
            local full_name = full_node_name(owner, short_name)

            if claimed_names[full_name] or raw_name_exists(full_name) then
                raise(
                    "E_NAME_CONFLICT",
                    owner,
                    "name",
                    "unregistered owner-namespaced item name",
                    short_name
                )
            end
            if registered_count >= MAX_NODES_PER_OWNER then
                raise(
                    "E_REGISTRATION_LIMIT",
                    owner,
                    "nodes",
                    "at most 4096 successful node registrations per owner",
                    registered_count
                )
            end

            local engine_definition = node_definition.build(owner, definition)
            local registered, engine_failure = pcall(
                core.register_node,
                full_name,
                engine_definition
            )
            if not registered then
                try_exact_cleanup(full_name, engine_definition)
                raise(
                    "E_ENGINE_REGISTRATION",
                    owner,
                    "definition",
                    "successful Luanti node registration",
                    engine_failure
                )
            end

            claimed_names[full_name] = true
            registered_count = registered_count + 1
            return full_name
        end

        services_by_owner[owner] = service
        return service
    end

    return node_registry
end
