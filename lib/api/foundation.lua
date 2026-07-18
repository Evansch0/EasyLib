return function(context_registry, read_only)
    local foundation = {}

    -- @public easier.mod
    function foundation.mod(name, options)
        return context_registry.claim(name, options)
    end

    return read_only.freeze(foundation, {
        consumer = "easier",
        path = "easier",
    })
end
