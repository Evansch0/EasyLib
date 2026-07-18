local function child_path(parent_path, key)
    if type(key) == "string" and string.match(key, "^[A-Za-z_][A-Za-z0-9_]*$") then
        return parent_path .. "." .. key
    end
    if type(key) == "number" then
        return parent_path .. "[" .. key .. "]"
    end
    return parent_path .. "[unknown]"
end

return function(diagnostics)
    local read_only = {}
    local proxy_by_source = {}

    local function freeze(source, options)
        options = options or {}
        if type(source) ~= "table" then
            diagnostics.raise("E_ARGUMENT_TYPE", {
                consumer = options.consumer,
                operation = "read_only.freeze",
                path = options.path or "value",
                expected = "table",
                received = source,
            }, 4)
        end

        local existing = proxy_by_source[source]
        if existing then
            return existing
        end

        local consumer = options.consumer
        local path = options.path or "value"
        local proxy = {}
        proxy_by_source[source] = proxy

        setmetatable(proxy, {
            __index = function(_, key)
                local value = rawget(source, key)
                if type(value) == "table" then
                    return freeze(value, {
                        consumer = consumer,
                        path = child_path(path, key),
                    })
                end
                return value
            end,
            __metatable = "easier read-only proxy",
            __newindex = function(_, key, value)
                diagnostics.raise("E_READ_ONLY", {
                    consumer = consumer,
                    operation = "assign",
                    path = child_path(path, key),
                    expected = "read-only value",
                    received = value,
                }, 3)
            end,
            __tostring = function()
                return "easier read-only proxy"
            end,
        })

        return proxy
    end

    read_only.freeze = freeze
    return read_only
end
