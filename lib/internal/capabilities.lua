return function(core, diagnostics)
    local capabilities = {}

    local function feature_is_supported(feature_name)
        if type(core.has_feature) == "function" then
            return core.has_feature(feature_name) == true
        end

        if type(core.features) == "table" then
            return core.features[feature_name] == true
        end

        return false
    end

    function capabilities.resolve(consumer, requires, optional)
        local resolved = {}

        for index, feature_name in ipairs(requires) do
            local supported = feature_is_supported(feature_name)
            if not supported then
                diagnostics.raise("E_UNSUPPORTED_CAPABILITY", {
                    consumer = consumer,
                    operation = "easier.mod",
                    path = "options.requires[" .. index .. "]",
                    expected = "supported core feature",
                    received = supported,
                }, 3)
            end
            resolved[feature_name] = true
        end

        for _, feature_name in ipairs(optional) do
            resolved[feature_name] = feature_is_supported(feature_name)
        end

        return resolved
    end

    return capabilities
end
