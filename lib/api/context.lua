return function(
    node_registry,
    screen_registry,
    crate_registry,
    physics_registry,
    entity_registry
)
    local context_factory = {}

    function context_factory.create(owner, capabilities)
        return {
            capabilities = capabilities,
            crates = crate_registry.for_owner(owner),
            entities = entity_registry.for_owner(owner),
            name = owner,
            nodes = node_registry.for_owner(owner),
            physics = physics_registry.for_owner(owner),
            ui = screen_registry.for_owner(owner),
        }
    end

    return context_factory
end
