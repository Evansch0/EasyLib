return function(screen_registry, status_registry)
    local services_by_owner = {}
    local ui_registry = {}

    function ui_registry.for_owner(owner)
        local existing = services_by_owner[owner]
        if existing then
            return existing
        end
        local screens = screen_registry.for_owner(owner)
        local statuses = status_registry.for_owner(owner)
        local service = {
            screen = screens.screen,
            status = statuses.status,
        }
        services_by_owner[owner] = service
        return service
    end

    return ui_registry
end
