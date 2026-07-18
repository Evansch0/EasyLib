local MAX_SCREENS_PER_OWNER = 256
local MAX_SHORT_NAME_BYTES = 64

return function(
    core,
    diagnostics,
    session_data,
    view_factory,
    compiler,
    screen_definition,
    session_router,
    read_only
)
    local screen_registry = {}
    local owner_states = {}
    local services_by_owner = {}

    local function raise(code, consumer, operation, path, expected, received)
        diagnostics.raise(code, {
            consumer = consumer,
            operation = operation,
            path = path,
            expected = expected,
            received = received,
        }, 5)
    end

    local function require_current_owner(owner, operation)
        operation = operation or "mod.ui.screen"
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

    local function validated_short_name(owner, short_name, operation)
        if type(short_name) ~= "string" then
            raise(
                "E_ARGUMENT_TYPE",
                owner,
                operation,
                "name",
                "lowercase short-name string",
                short_name
            )
        end
        if short_name == "" or #short_name > MAX_SHORT_NAME_BYTES or
            not string.match(short_name, "^[a-z0-9][a-z0-9_]*$") then
            raise(
                "E_ARGUMENT_VALUE",
                owner,
                operation,
                "name",
                "1 to 64 byte lowercase short name",
                short_name
            )
        end
        return short_name
    end

    local function live_player_name(owner, player)
        local player_type = type(player)
        if player_type ~= "table" and player_type ~= "userdata" then
            raise(
                "E_ARGUMENT_TYPE",
                owner,
                "screen.show",
                "player",
                "live player ObjectRef",
                player
            )
        end
        local accessed, is_player_method, name_method = pcall(function()
            return player.is_player, player.get_player_name
        end)
        if not accessed or type(is_player_method) ~= "function" or
            type(name_method) ~= "function" then
            raise(
                "E_ARGUMENT_VALUE",
                owner,
                "screen.show",
                "player",
                "live player ObjectRef",
                player
            )
        end
        local checked, is_player = pcall(is_player_method, player)
        local named, player_name = pcall(name_method, player)
        if not checked or is_player ~= true or not named or
            type(player_name) ~= "string" or player_name == "" or
            core.get_player_by_name(player_name) ~= player then
            raise(
                "E_ARGUMENT_VALUE",
                owner,
                "screen.show",
                "player",
                "currently connected player ObjectRef",
                player
            )
        end
        return player_name
    end

    local function selected_version(player_name)
        local read, information = pcall(core.get_player_information, player_name)
        if not read or type(information) ~= "table" then
            return 1
        end
        local version = rawget(information, "formspec_version")
        if type(version) ~= "number" or version % 1 ~= 0 or version < 1 then
            return 1
        end
        return math.min(version, 10)
    end

    local function raise_data_problem(owner, data_problem)
        raise(
            "E_ARGUMENT_VALUE",
            owner,
            "screen.show",
            data_problem.path or "data",
            data_problem.expected or "valid bounded session data",
            data_problem
        )
    end

    local function compile_screen(screen, data, version)
        local cache = screen.cache
        if cache and cache.version == version and
            session_data.equal(cache.data, data) then
            return compiler.copy_result(cache.compiled)
        end

        local render_data, copy_problem = session_data.copy(data)
        if copy_problem then
            raise_data_problem(screen.consumer, copy_problem)
        end
        local invocation = view_factory.create(
            screen.consumer,
            screen.definition.allow_raw
        )
        local rendered, view = pcall(
            screen.definition.render,
            render_data,
            invocation.ui
        )
        if not rendered then
            raise(
                "E_UI_RENDER",
                screen.consumer,
                "screen.show",
                "definition.render",
                "successful render callback",
                view
            )
        end

        local compiled, compile_problem = compiler.compile(
            invocation,
            view,
            screen.definition.events,
            version
        )
        if compile_problem then
            local code = compile_problem.code == "client_unsupported" and
                "E_CLIENT_UNSUPPORTED" or "E_UI_RENDER"
            raise(
                code,
                screen.consumer,
                "screen.show",
                compile_problem.path,
                compile_problem.expected,
                compile_problem
            )
        end

        local cache_data = assert(session_data.copy(data))
        screen.cache = {
            compiled = compiler.copy_result(compiled),
            data = cache_data,
            version = version,
        }
        return compiled
    end

    local function show_screen(screen, player, data)
        local player_name = live_player_name(screen.consumer, player)
        local data_copy, data_problem = session_data.copy(data)
        if data_problem then
            raise_data_problem(screen.consumer, data_problem)
        end
        local compiled = compile_screen(
            screen,
            data_copy,
            selected_version(player_name)
        )
        local session, route_problem = session_router.show(
            screen,
            player_name,
            compiled,
            data_copy
        )
        if route_problem then
            local code = route_problem.code == "session_limit" and
                "E_SESSION_LIMIT" or "E_UI_DISPLAY"
            raise(
                code,
                screen.consumer,
                "screen.show",
                route_problem.path,
                route_problem.expected,
                route_problem
            )
        end
        return session
    end

    local function create_screen(owner, name, definition, sequence)
        local screen = {
            cache = nil,
            consumer = owner,
            definition = definition,
            event_handlers = definition.events,
            name = name,
            sequence = sequence,
        }
        local source = { name = name }

        -- @public screen.show
        function source.show(player, data)
            return show_screen(screen, player, data)
        end

        screen.handle = read_only.freeze(source, {
            consumer = owner,
            path = "screen",
        })
        return screen
    end

    local function owner_state(owner)
        local existing = owner_states[owner]
        if existing then
            return existing
        end
        local state = {
            claimed_names = {},
            screen_count = 0,
        }
        owner_states[owner] = state
        return state
    end

    local function prepare_screen(owner, full_name, definition, operation)
        local state = owner_state(owner)
        if state.claimed_names[full_name] then
            raise(
                "E_SCREEN_CONFLICT",
                owner,
                operation,
                "name",
                "unregistered owner-namespaced screen name",
                full_name
            )
        end
        if state.screen_count >= MAX_SCREENS_PER_OWNER then
            raise(
                "E_SCREEN_LIMIT",
                owner,
                operation,
                "screens",
                "at most 256 successful screen registrations per owner",
                state.screen_count
            )
        end

        local copied_definition = screen_definition.build(owner, definition)
        local sequence, sequence_problem = session_router.claim_screen()
        if sequence_problem then
            raise(
                "E_SESSION_LIMIT",
                owner,
                operation,
                sequence_problem.path,
                sequence_problem.expected,
                sequence_problem
            )
        end
        local screen = create_screen(
            owner,
            full_name,
            copied_definition,
            sequence
        )
        local committed = false
        return {
            commit = function()
                if committed then
                    return screen.handle
                end
                state.claimed_names[full_name] = screen
                state.screen_count = state.screen_count + 1
                committed = true
                return screen.handle
            end,
        }
    end

    function screen_registry.prepare_crate(owner, short_name, definition)
        local operation = "mod.crates.register"
        require_current_owner(owner, operation)
        local validated = validated_short_name(
            owner,
            short_name,
            operation
        )
        return prepare_screen(
            owner,
            owner .. ":easier_crate:" .. validated,
            definition,
            operation
        )
    end

    function screen_registry.for_owner(owner)
        local existing = services_by_owner[owner]
        if existing then
            return existing
        end
        local service = {}

        -- @public mod.ui.screen
        function service.screen(short_name, definition)
            require_current_owner(owner)
            local validated = validated_short_name(
                owner,
                short_name,
                "mod.ui.screen"
            )
            return prepare_screen(
                owner,
                owner .. ":" .. validated,
                definition,
                "mod.ui.screen"
            ).commit()
        end

        services_by_owner[owner] = service
        return service
    end

    return screen_registry
end
