return function(profile_registry, control_registry, volume_registry)
    local registry = {}
    local services_by_owner = {}

    function registry.for_owner(owner)
        local existing = services_by_owner[owner]
        if existing then
            return existing
        end
        local profile_service = profile_registry.for_owner(owner)
        local control_service = control_registry.for_owner(owner)
        local volume_service = volume_registry.for_owner(owner)
        local service = {
            players = {
                control = control_service.players.control,
                profile = profile_service.players.profile,
                volume = volume_service.players.volume,
            },
        }
        services_by_owner[owner] = service
        return service
    end

    return registry
end
