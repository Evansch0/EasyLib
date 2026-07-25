local DEFAULT_COMPONENT_LIMIT = 256
local DEFAULT_COMPOSITION_LIMIT = 256
local MAXIMUM_COMPONENTS_PER_COMPOSITION = 8

return function(
    core,
    diagnostics,
    component_definition,
    component_composer,
    read_only,
    options
)
    options = options or {}
    local component_limit = options.component_limit or DEFAULT_COMPONENT_LIMIT
    local composition_limit = options.composition_limit or
        DEFAULT_COMPOSITION_LIMIT
    local registry = {}
    local records_by_handle = setmetatable({}, { __mode = "k" })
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

    local function require_current_owner(owner, operation)
        local current_modname = core.get_current_modname()
        if type(current_modname) ~= "string" or current_modname == "" then
            raise(
                "E_LOAD_TIME_REQUIRED",
                owner,
                operation,
                "caller",
                "active Luanti mod load",
                current_modname
            )
        end
        if current_modname ~= owner then
            raise(
                "E_CALLER_MISMATCH",
                owner,
                operation,
                "caller",
                "bound owner as current loading mod",
                current_modname
            )
        end
    end

    local function public_component(owner, definition)
        local handle = read_only.freeze({}, {
            consumer = owner,
            path = "entity_component",
        })
        records_by_handle[handle] = {
            definition = definition,
            owner = owner,
        }
        return handle
    end

    local function copy_component_list(owner, components)
        local operation = "mod.entities.compose"
        if type(components) ~= "table" then
            raise(
                "E_ARGUMENT_TYPE",
                owner,
                operation,
                "components",
                "dense list of 1 through 8 component handles",
                components
            )
        end
        if getmetatable(components) ~= nil then
            raise(
                "E_ARGUMENT_VALUE",
                owner,
                operation,
                "components",
                "plain dense list without metatable",
                components
            )
        end

        local count = 0
        for key in next, components do
            if type(key) ~= "number" or key ~= math.floor(key) or
                key < 1 or key > MAXIMUM_COMPONENTS_PER_COMPOSITION then
                raise(
                    "E_ARGUMENT_VALUE",
                    owner,
                    operation,
                    "components[key]",
                    "integer index from 1 through 8",
                    key
                )
            end
            count = count + 1
        end
        if count < 1 or count > MAXIMUM_COMPONENTS_PER_COMPOSITION then
            raise(
                "E_ARGUMENT_VALUE",
                owner,
                operation,
                "components",
                "dense list of 1 through 8 component handles",
                components
            )
        end

        local definitions = {}
        local seen = {}
        for index = 1, count do
            local handle = rawget(components, index)
            if handle == nil then
                raise(
                    "E_ARGUMENT_VALUE",
                    owner,
                    operation,
                    "components",
                    "dense list without gaps",
                    components
                )
            end
            local record = records_by_handle[handle]
            if not record or record.owner ~= owner then
                raise(
                    "E_ARGUMENT_VALUE",
                    owner,
                    operation,
                    "components[" .. index .. "]",
                    "component handle created by the same owner",
                    handle
                )
            end
            if seen[handle] then
                raise(
                    "E_ARGUMENT_VALUE",
                    owner,
                    operation,
                    "components[" .. index .. "]",
                    "distinct component handle",
                    handle
                )
            end
            seen[handle] = true
            definitions[index] = record.definition
        end
        return definitions
    end

    local function create_service(owner)
        local component_count = 0
        local composition_count = 0
        local service = {}

        -- @public mod.entities.component
        function service.component(definition)
            local operation = "mod.entities.component"
            require_current_owner(owner, operation)
            if component_count >= component_limit then
                raise(
                    "E_REGISTRATION_LIMIT",
                    owner,
                    operation,
                    "owner.entity_components",
                    string.format(
                        "fewer than %d completed entity components",
                        component_limit
                    ),
                    component_count
                )
            end
            local owned = component_definition.build(owner, definition)
            component_count = component_count + 1
            return public_component(owner, owned)
        end

        -- @public mod.entities.compose
        function service.compose(components)
            local operation = "mod.entities.compose"
            require_current_owner(owner, operation)
            if composition_count >= composition_limit then
                raise(
                    "E_REGISTRATION_LIMIT",
                    owner,
                    operation,
                    "owner.entity_compositions",
                    string.format(
                        "fewer than %d completed entity compositions",
                        composition_limit
                    ),
                    composition_count
                )
            end
            local definitions = copy_component_list(owner, components)
            local handler = component_composer.create(definitions)
            composition_count = composition_count + 1
            return handler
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
