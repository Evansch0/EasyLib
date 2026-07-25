return function(
    node_registry,
    ui_registry,
    crate_registry,
    player_registry,
    entity_registry,
    item_registry
)
    local context_factory = {}

    function context_factory.create(owner, capabilities)
        return {
            capabilities = capabilities,
            crates = crate_registry.for_owner(owner),
            entities = entity_registry.for_owner(owner),
            items = item_registry.for_owner(owner),
            name = owner,
            nodes = node_registry.for_owner(owner),
            physics = player_registry.for_owner(owner),
            ui = ui_registry.for_owner(owner),
        }
    end

    return context_factory
end
