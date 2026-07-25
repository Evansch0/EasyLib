local DEFAULT_ENTITY_TYPE_LIMIT = 256
local MAXIMUM_SHORT_NAME_BYTES = 64

return function(
    core,
    diagnostics,
    entity_definition,
    controller_runtime,
    motion_vector,
    read_only,
    controller_persistence,
    component_registry,
    options
)
    options = options or {}
    local entity_type_limit = options.entity_type_limit or
        DEFAULT_ENTITY_TYPE_LIMIT
    local entity_registry = {}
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
                "mod.entities.register",
                "caller",
                "active Luanti mod load",
                current_modname
            )
        end
        if current_modname ~= owner then
            raise(
                "E_CALLER_MISMATCH",
                owner,
                "mod.entities.register",
                "caller",
                "bound owner as current loading mod",
                current_modname
            )
        end
    end

    local function require_engine_contract(owner)
        local supported = false
        if type(core.has_feature) == "function" then
            local checked, available = pcall(
                core.has_feature,
                "object_step_has_moveresult"
            )
            supported = checked and available == true
        elseif type(core.features) == "table" then
            supported = rawget(
                core.features,
                "object_step_has_moveresult"
            ) == true
        end
        if not supported or type(core.register_entity) ~= "function" or
            type(core.add_entity) ~= "function" or
            type(core.registered_entities) ~= "table" then
            raise(
                "E_UNSUPPORTED_CAPABILITY",
                owner,
                "mod.entities.register",
                "core.entity_controller",
                "moveresult entity registration and spawn APIs",
                supported
            )
        end
    end

    local function full_entity_name(owner, short_name)
        if type(short_name) ~= "string" then
            raise(
                "E_ARGUMENT_TYPE",
                owner,
                "mod.entities.register",
                "name",
                "lowercase short-name string",
                short_name
            )
        end
        if short_name == "" or #short_name > MAXIMUM_SHORT_NAME_BYTES or
            not string.match(short_name, "^[a-z0-9][a-z0-9_]*$") then
            raise(
                "E_ARGUMENT_VALUE",
                owner,
                "mod.entities.register",
                "name",
                "1 to 64 byte lowercase short name",
                short_name
            )
        end
        return owner .. ":" .. short_name
    end

    local function prepare_persistence(owner, definition)
        if definition.persistence == nil then
            return
        end
        if type(controller_persistence) ~= "table" or
            type(controller_persistence.create) ~= "function" or
            type(core.parse_json) ~= "function" or
            type(core.write_json) ~= "function" then
            raise(
                "E_UNSUPPORTED_CAPABILITY",
                owner,
                "mod.entities.register",
                "core.entity_staticdata_json",
                "working JSON parser and writer for persistent entities",
                controller_persistence
            )
        end

        local created, adapter, problem = pcall(
            controller_persistence.create,
            definition.persistence,
            definition.states,
            definition.fixed_step,
            definition.initial_state,
            core.parse_json,
            core.write_json
        )
        if not created or adapter == nil then
            raise(
                "E_UNSUPPORTED_CAPABILITY",
                owner,
                "mod.entities.register",
                "core.entity_staticdata_json",
                "working bounded JSON codec for persistent entities",
                problem
            )
        end
        definition.persistence_adapter = adapter
    end

    local function public_entity_type(owner, full_name, prototype)
        local source = {}

        -- @public entity_type.spawn
        function source.spawn(position)
            local owned_position = motion_vector.copy(position)
            if not owned_position then
                raise(
                    "E_ARGUMENT_VALUE",
                    owner,
                    "entity_type.spawn",
                    "position",
                    "exact finite world position from -65536 through 65536",
                    position
                )
            end
            if rawget(core.registered_entities, full_name) ~= prototype then
                raise(
                    "E_ENTITY_SPAWN",
                    owner,
                    "entity_type.spawn",
                    "registered_entity",
                    "original registered entity prototype",
                    core.registered_entities
                )
            end

            local spawned, object = pcall(
                core.add_entity,
                owned_position,
                full_name
            )
            if not spawned or object == nil then
                raise(
                    "E_ENTITY_SPAWN",
                    owner,
                    "entity_type.spawn",
                    "position",
                    "successful Luanti entity spawn in an available mapblock",
                    object
                )
            end
            return object
        end

        return read_only.freeze(source, {
            consumer = owner,
            path = "entity_type",
        })
    end

    local function create_service(owner)
        local claimed_names = {}
        local registered_count = 0
        local component_service = component_registry.for_owner(owner)
        local service = {
            component = component_service.component,
            compose = component_service.compose,
        }

        -- @public mod.entities.register
        function service.register(short_name, definition)
            require_current_owner(owner)
            local full_name = full_entity_name(owner, short_name)
            require_engine_contract(owner)
            if claimed_names[full_name] or
                rawget(core.registered_entities, full_name) ~= nil then
                raise(
                    "E_NAME_CONFLICT",
                    owner,
                    "mod.entities.register",
                    "name",
                    "unregistered owner-namespaced entity name",
                    short_name
                )
            end
            if registered_count >= entity_type_limit then
                raise(
                    "E_REGISTRATION_LIMIT",
                    owner,
                    "mod.entities.register",
                    "owner.entities",
                    string.format(
                        "fewer than %d completed entity registrations",
                        entity_type_limit
                    ),
                    registered_count
                )
            end

            local owned = entity_definition.build(owner, definition)
            prepare_persistence(owner, owned)
            local prototype = controller_runtime.create_prototype(
                owner,
                full_name,
                owned
            )
            local registered, engine_failure = pcall(
                core.register_entity,
                full_name,
                prototype
            )
            if not registered or
                rawget(core.registered_entities, full_name) ~= prototype then
                raise(
                    "E_ENGINE_REGISTRATION",
                    owner,
                    "mod.entities.register",
                    "definition",
                    "successful exact Luanti entity registration",
                    engine_failure
                )
            end

            claimed_names[full_name] = true
            registered_count = registered_count + 1
            return public_entity_type(owner, full_name, prototype)
        end

        return service
    end

    function entity_registry.for_owner(owner)
        local existing = services_by_owner[owner]
        if existing then
            return existing
        end
        local service = create_service(owner)
        services_by_owner[owner] = service
        return service
    end

    return entity_registry
end
