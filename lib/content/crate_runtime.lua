local MAX_CHANGES = 4294967295
local MAX_LABEL_BYTES = 128
local MAX_REQUEST_COUNT = 65535

local function is_positive_integer(value, maximum)
    return type(value) == "number" and value == value and
        value ~= math.huge and value ~= -math.huge and value % 1 == 0 and
        value >= 1 and value <= maximum
end

local function copy_position(position)
    return { x = position.x, y = position.y, z = position.z }
end

return function(core, access_policy, node_state_store)
    local crate_runtime = {}

    function crate_runtime.create(options)
        local consumer = options.consumer
        local definition = options.definition
        local node_name = options.node_name
        local failure_count = 0
        local screen_handle
        local state_store = node_state_store.create({
            consumer = consumer,
            initial_label = definition.label,
            node_name = node_name,
        })

        local function log_failure(operation, failure)
            failure_count = failure_count + 1
            local message = string.format(
                "[easier crate runtime] consumer=%s node=%s operation=%s " ..
                    "failures=%d error_type=%s",
                consumer,
                node_name,
                operation,
                failure_count,
                type(failure)
            )
            pcall(core.log, "error", message)
        end

        local function read_state(position, operation)
            local state, state_problem = state_store.load(position)
            if not state then
                log_failure(operation, state_problem)
                return nil
            end
            return state
        end

        local function initialize_state(position, operation)
            local state, state_problem = state_store.initialize(position)
            if not state then
                log_failure(operation, state_problem)
                return nil
            end
            return state
        end

        local function commit_state(position, state, operation)
            local committed, commit_problem = state_store.commit(position, state)
            if not committed then
                log_failure(operation, commit_problem)
                return false
            end
            return true
        end

        local function authorized_state(position, player, operation)
            local state = read_state(position, operation)
            if not state then
                return nil
            end
            local player_name = access_policy.authorize(
                position,
                player,
                node_name,
                state.owner
            )
            if not player_name then
                return nil
            end
            return state, player_name
        end

        local function set_infotext(position, state)
            core.get_meta(position):set_string(
                "infotext",
                "Protected crate: " .. state.label
            )
        end

        local function guarded(operation, safest_result, callback)
            return function(...)
                local succeeded, result = pcall(callback, ...)
                if succeeded then
                    return result
                end
                log_failure(operation, result)
                return safest_result
            end
        end

        local function construct(position)
            local metadata = core.get_meta(position)
            local inventory = metadata:get_inventory()
            if inventory:get_size("main") == 0 then
                inventory:set_size("main", definition.inventory.slots)
            end
            local state = initialize_state(position, "on_construct")
            if state then
                set_infotext(position, state)
            end
            core.get_node_timer(position):start(1)
        end

        local function claim_placer(position, placer)
            local player_name = access_policy.identify(
                position,
                placer,
                node_name
            )
            if not player_name then
                return
            end
            local initialized = initialize_state(position, "after_place_node")
            if not initialized then
                return
            end
            local state = {
                changes = 0,
                label = definition.label,
                owner = player_name,
            }
            if commit_state(position, state, "after_place_node") then
                set_infotext(position, state)
                core.get_node_timer(position):start(1)
            end
        end

        local function open_screen(position, _, clicker, itemstack)
            local state = authorized_state(position, clicker, "on_rightclick")
            if not state or not screen_handle then
                return itemstack
            end
            screen_handle.show(clicker, {
                label = state.label,
                owner = state.owner,
                position = copy_position(position),
            })
            return itemstack
        end

        local function save_label(session, event, data)
            local player = core.get_player_by_name(session.player_name)
            local state = authorized_state(data.position, player, "save")
            if not state then
                return
            end
            local label = event.values.label
            if type(label) ~= "string" or #label < 1 or
                #label > MAX_LABEL_BYTES or state.changes >= MAX_CHANGES then
                return
            end
            local replacement = {
                changes = state.changes + 1,
                label = label,
                owner = state.owner,
            }
            if commit_state(data.position, replacement, "save") then
                set_infotext(data.position, replacement)
            end
        end

        local function inventory_request(position, list_name, index, count, player)
            if list_name ~= "main" or
                not is_positive_integer(index, 32767) or
                not is_positive_integer(count, MAX_REQUEST_COUNT) then
                return 0
            end
            if not authorized_state(position, player, "inventory") then
                return 0
            end
            return count
        end

        local function stack_count(stack)
            local stack_type = type(stack)
            if stack_type ~= "table" and stack_type ~= "userdata" then
                return nil
            end
            local accessed, method = pcall(function()
                return stack.get_count
            end)
            if not accessed or type(method) ~= "function" then
                return nil
            end
            local read, count = pcall(method, stack)
            if not read or not is_positive_integer(count, MAX_REQUEST_COUNT) then
                return nil
            end
            return count
        end

        local function allow_move(
            position,
            from_list,
            from_index,
            to_list,
            to_index,
            count,
            player
        )
            if from_list ~= "main" or to_list ~= "main" or
                not is_positive_integer(from_index, 32767) or
                not is_positive_integer(to_index, 32767) then
                return 0
            end
            return inventory_request(
                position,
                "main",
                from_index,
                count,
                player
            )
        end

        local function allow_stack(position, list_name, index, stack, player)
            local count = stack_count(stack)
            if not count then
                return 0
            end
            return inventory_request(
                position,
                list_name,
                index,
                count,
                player
            )
        end

        local function can_dig(position, player)
            if not authorized_state(position, player, "can_dig") then
                return false
            end
            local inventory = core.get_meta(position):get_inventory()
            return inventory:is_empty("main") == true
        end

        local function audit(position)
            local node = core.get_node(position)
            if type(node) ~= "table" or node.name ~= node_name then
                return false
            end
            local state = read_state(position, "on_timer")
            if state then
                set_infotext(position, state)
            end
            return false
        end

        local screen_width = math.max(definition.inventory.columns, 8) + 1
        local player_inventory_y = definition.inventory.rows + 3.5
        local screen_definition = {
            events = {
                save = guarded("save", nil, save_label),
            },
            render = function(data, ui)
                return ui.form({
                    height = definition.inventory.rows + 7.5,
                    width = screen_width,
                }, {
                    ui.label({
                        text = data.label,
                        x = 0.5,
                        y = 0.5,
                    }),
                    ui.label({
                        text = "Owner: " .. data.owner,
                        x = 0.5,
                        y = 1,
                    }),
                    ui.field({
                        height = 0.75,
                        id = "label",
                        label = "",
                        max_bytes = MAX_LABEL_BYTES,
                        value = data.label,
                        width = screen_width - 3.25,
                        x = 0.5,
                        y = 1.5,
                    }),
                    ui.button({
                        height = 0.75,
                        id = "save",
                        text = "Save",
                        width = 2,
                        x = screen_width - 2.5,
                        y = 1.5,
                    }),
                    ui.inventory({
                        columns = definition.inventory.columns,
                        list = "main",
                        location = {
                            position = data.position,
                            type = "node",
                        },
                        rows = definition.inventory.rows,
                        x = 0.5,
                        y = 2.75,
                    }),
                    ui.inventory({
                        columns = 8,
                        list = "main",
                        location = "current_player",
                        rows = 4,
                        x = 0.5,
                        y = player_inventory_y,
                    }),
                })
            end,
        }

        local callbacks = {
            after_place_node = guarded(
                "after_place_node",
                nil,
                claim_placer
            ),
            allow_metadata_inventory_move = guarded(
                "allow_metadata_inventory_move",
                0,
                allow_move
            ),
            allow_metadata_inventory_put = guarded(
                "allow_metadata_inventory_put",
                0,
                allow_stack
            ),
            allow_metadata_inventory_take = guarded(
                "allow_metadata_inventory_take",
                0,
                allow_stack
            ),
            can_dig = guarded("can_dig", false, can_dig),
            on_blast = function()
                return nil
            end,
            on_construct = guarded("on_construct", nil, construct),
            on_rightclick = guarded(
                "on_rightclick",
                nil,
                open_screen
            ),
            on_timer = guarded("on_timer", false, audit),
        }

        local runtime = {
            callbacks = callbacks,
            screen_definition = screen_definition,
            state_store = state_store,
        }

        function runtime.bind_screen(handle)
            if screen_handle ~= nil or type(handle) ~= "table" or
                type(handle.show) ~= "function" then
                error("crate_runtime: invalid screen binding", 2)
            end
            screen_handle = handle
        end

        return runtime
    end

    return crate_runtime
end
