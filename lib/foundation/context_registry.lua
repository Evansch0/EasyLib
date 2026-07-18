return function(
    core,
    diagnostics,
    validation,
    capabilities,
    read_only,
    context_factory
)
    local context_registry = {}
    local claims_by_name = {}

    local function raise(code, consumer, path, expected, received)
        diagnostics.raise(code, {
            consumer = consumer,
            operation = "easier.mod",
            path = path,
            expected = expected,
            received = received,
        }, 4)
    end

    function context_registry.claim(name, options)
        local request = validation.validate_mod_request(name, options)
        local current_modname = core.get_current_modname()

        if type(current_modname) ~= "string" or current_modname == "" then
            raise(
                "E_LOAD_TIME_REQUIRED",
                request.name,
                "caller",
                "active Luanti mod load",
                current_modname
            )
        end
        if current_modname ~= request.name then
            raise(
                "E_CALLER_MISMATCH",
                request.name,
                "name",
                "current loading mod name",
                current_modname
            )
        end

        local existing = claims_by_name[request.name]
        if existing then
            if validation.requests_are_equal(existing.request, request) then
                return existing.context
            end
            raise(
                "E_OWNER_CONFLICT",
                request.name,
                "options",
                "same canonical owner request",
                options
            )
        end

        local resolved_capabilities = capabilities.resolve(
            request.name,
            request.requires,
            request.optional
        )
        local context = read_only.freeze(context_factory.create(
            request.name,
            resolved_capabilities
        ), {
            consumer = request.name,
            path = "context",
        })

        claims_by_name[request.name] = {
            context = context,
            request = request,
        }
        return context
    end

    return context_registry
end
