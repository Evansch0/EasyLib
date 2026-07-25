local MAX_RECIPE_ATTEMPTS_PER_OWNER = 4096

return function(core, diagnostics, recipe_definition)
    local recipe_registry = {}
    local services_by_owner = {}

    local function raise(code, consumer, path, expected, received)
        diagnostics.raise(code, {
            consumer = consumer,
            operation = "mod.items.shapeless",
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

    local function require_engine_capability(owner)
        if type(core.register_craft) ~= "function" or
            type(core.registered_items) ~= "table" then
            raise(
                "E_UNSUPPORTED_CAPABILITY",
                owner,
                "core.register_craft",
                "Luanti craft registration and raw item registry",
                core.register_craft
            )
        end
    end

    local function require_registered_items(owner, exact_references)
        for index = 1, #exact_references do
            local reference = exact_references[index]
            if rawget(core.registered_items, reference.name) == nil then
                raise(
                    "E_ARGUMENT_VALUE",
                    owner,
                    reference.path,
                    "already registered exact item name",
                    reference.name
                )
            end
        end
    end

    function recipe_registry.for_owner(owner)
        local existing = services_by_owner[owner]
        if existing then
            return existing
        end

        local attempted_count = 0
        local claimed_recipes = {}
        local service = {}

        -- @public mod.items.shapeless
        function service.shapeless(definition)
            require_current_owner(owner)
            require_engine_capability(owner)
            if attempted_count >= MAX_RECIPE_ATTEMPTS_PER_OWNER then
                raise(
                    "E_REGISTRATION_LIMIT",
                    owner,
                    "items.shapeless",
                    "at most 4096 attempted shapeless recipes per owner",
                    attempted_count
                )
            end

            local prepared = recipe_definition.build(owner, definition)
            if claimed_recipes[prepared.claim_key] then
                raise(
                    "E_RECIPE_CONFLICT",
                    owner,
                    "definition",
                    "unclaimed owner shapeless recipe",
                    definition
                )
            end
            require_registered_items(owner, prepared.exact_references)

            claimed_recipes[prepared.claim_key] = true
            attempted_count = attempted_count + 1
            local registered, engine_failure = pcall(
                core.register_craft,
                prepared.engine_definition
            )
            if not registered then
                raise(
                    "E_ENGINE_REGISTRATION",
                    owner,
                    "definition",
                    "successful Luanti shapeless recipe registration",
                    engine_failure
                )
            end
            return prepared.output_name
        end

        services_by_owner[owner] = service
        return service
    end

    return recipe_registry
end
