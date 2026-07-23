local MAXIMUM_ELAPSED_TIME = 3600
local MAXIMUM_STEP_TIME = 0.25
local ZERO_VECTOR = { x = 0, y = 0, z = 0 }

local COMMAND_FIELDS = {
    acceleration = true,
    state = true,
    velocity = true,
}

return function(core, motion_vector, collision_snapshot, fixed_step)
    local controller_runtime = {}

    local function call_method(object, method_name, argument)
        local found, method = pcall(function()
            return object[method_name]
        end)
        if not found or type(method) ~= "function" then
            return false
        end
        if argument == nil then
            return pcall(method, object)
        end
        return pcall(method, object, argument)
    end

    local function read_vector(object, method_name)
        local called, value = call_method(object, method_name)
        if not called then
            return nil
        end
        return motion_vector.copy_engine(value)
    end

    local function write_vector(object, method_name, value)
        local called = call_method(object, method_name, value)
        return called == true
    end

    local function best_effort_stop(object)
        if object == nil then
            return
        end
        write_vector(object, "set_acceleration", ZERO_VECTOR)
        write_vector(object, "set_velocity", ZERO_VECTOR)
    end

    local function report_once(instance, stage, category)
        if instance.reported then
            return
        end
        instance.reported = true
        local message = string.format(
            "[easier E_ENTITY_RUNTIME] consumer=%s entity=%s stage=%s category=%s",
            instance.owner,
            instance.entity_name,
            stage,
            category
        )
        pcall(core.log, "error", message)
    end

    local function disable(instance, stage, category)
        instance.active = false
        report_once(instance, stage, category)
        best_effort_stop(instance.object)
    end

    local function create_instance(owner, entity_name, definition, object)
        local persistence = definition.persistence_adapter
        return {
            active = true,
            definition = definition,
            entity_name = entity_name,
            object = object,
            owner = owner,
            fixed_accumulator = 0,
            last_serialized = persistence and
                persistence:initial_serialized() or nil,
            pending_movement = collision_snapshot.empty(false),
            persistence = persistence,
            persistence_locked = false,
            reported = false,
            state = definition.initial_state,
            state_elapsed = 0,
        }
    end

    local function apply_initial_motion(instance)
        local acceleration = read_vector(instance.object, "get_acceleration")
        local velocity = read_vector(instance.object, "get_velocity")
        if not acceleration or not velocity then
            disable(instance, "activate", "object_read_failure")
            return
        end

        if not motion_vector.equal(
            acceleration,
            instance.definition.initial_acceleration
        ) and not write_vector(
            instance.object,
            "set_acceleration",
            instance.definition.initial_acceleration
        ) then
            disable(instance, "activate", "motion_write_failure")
            return
        end
        if not motion_vector.equal(
            velocity,
            instance.definition.initial_velocity
        ) and not write_vector(
            instance.object,
            "set_velocity",
            instance.definition.initial_velocity
        ) then
            disable(instance, "activate", "motion_write_failure")
        end
    end

    local function activation_time_is_valid(dtime_s)
        return type(dtime_s) == "number" and
            dtime_s == dtime_s and
            dtime_s ~= math.huge and
            dtime_s ~= -math.huge and
            dtime_s >= 0
    end

    local function activate_instance(instance, staticdata, dtime_s)
        if instance.persistence == nil then
            if staticdata ~= nil and staticdata ~= "" then
                disable(instance, "activate", "unexpected_staticdata")
                return
            end
            apply_initial_motion(instance)
            return
        end

        if not activation_time_is_valid(dtime_s) then
            if type(staticdata) == "string" and staticdata ~= "" then
                instance.last_serialized = staticdata
            end
            instance.persistence_locked = true
            disable(instance, "activate", "restore_failure")
            return
        end
        if staticdata == nil or staticdata == "" then
            apply_initial_motion(instance)
            return
        end

        if type(staticdata) == "string" then
            instance.last_serialized = staticdata
        end
        local snapshot = instance.persistence:restore(staticdata)
        if not snapshot then
            instance.persistence_locked = true
            disable(instance, "activate", "restore_failure")
            return
        end
        instance.fixed_accumulator = snapshot.fixed_accumulator
        instance.state = snapshot.state
        instance.state_elapsed = snapshot.state_elapsed
    end

    local function save_instance(instance)
        if instance.persistence_locked then
            return instance.last_serialized
        end
        local serialized = instance.persistence:serialize({
            fixed_accumulator = instance.fixed_accumulator,
            state = instance.state,
            state_elapsed = instance.state_elapsed,
        })
        if not serialized then
            instance.persistence_locked = true
            disable(instance, "save", "save_failure")
            return instance.last_serialized
        end
        instance.last_serialized = serialized
        return serialized
    end

    local function copy_command(command, definition)
        if command == nil then
            return {}
        end
        if type(command) ~= "table" or getmetatable(command) ~= nil then
            return nil
        end

        local field_count = 0
        for key in next, command do
            field_count = field_count + 1
            if field_count > 3 or type(key) ~= "string" or
                not COMMAND_FIELDS[key] then
                return nil
            end
        end

        local copy = {}
        local requested_state = rawget(command, "state")
        if requested_state ~= nil then
            if type(requested_state) ~= "string" or
                rawget(definition.states, requested_state) == nil then
                return nil
            end
            copy.state = requested_state
        end

        for _, field in ipairs({ "acceleration", "velocity" }) do
            local value = rawget(command, field)
            if value ~= nil then
                local vector = motion_vector.copy(value)
                if not vector then
                    return nil
                end
                copy[field] = vector
            end
        end
        return copy
    end

    local function read_motion_frame(instance, effective_time, dropped_time, movement)
        local position = read_vector(instance.object, "get_pos")
        local velocity = read_vector(instance.object, "get_velocity")
        local acceleration = read_vector(instance.object, "get_acceleration")
        if not position or not velocity or not acceleration then
            return nil
        end

        instance.state_elapsed = math.min(
            MAXIMUM_ELAPSED_TIME,
            instance.state_elapsed + effective_time
        )
        return {
            acceleration = acceleration,
            dtime = effective_time,
            dropped_time = dropped_time,
            movement = movement,
            position = position,
            state = instance.state,
            state_elapsed = instance.state_elapsed,
            velocity = velocity,
        }
    end

    local function apply_command(instance, frame, command)
        if command.acceleration and not motion_vector.equal(
            command.acceleration,
            frame.acceleration
        ) and not write_vector(
            instance.object,
            "set_acceleration",
            command.acceleration
        ) then
            return false
        end
        if command.velocity and not motion_vector.equal(
            command.velocity,
            frame.velocity
        ) and not write_vector(
            instance.object,
            "set_velocity",
            command.velocity
        ) then
            return false
        end

        if command.state and command.state ~= instance.state then
            instance.state = command.state
            instance.state_elapsed = 0
        end
        return true
    end

    local function dispatch_handler(
        instance,
        effective_time,
        dropped_time,
        movement
    )
        local frame = read_motion_frame(
            instance,
            effective_time,
            dropped_time,
            movement
        )
        if not frame then
            disable(instance, "step", "object_read_failure")
            return false
        end

        local handler = rawget(instance.definition.states, instance.state)
        local called, command = pcall(handler, frame)
        if not called then
            disable(instance, "step", "handler_failure")
            return false
        end

        local copied_command = copy_command(command, instance.definition)
        if not copied_command then
            disable(instance, "step", "invalid_command")
            return false
        end
        if not apply_command(instance, frame, copied_command) then
            disable(instance, "step", "motion_write_failure")
            return false
        end
        return true
    end

    local function step_native(instance, dtime, movement)
        local effective_time = math.min(dtime, MAXIMUM_STEP_TIME)
        local dropped_time = math.min(
            MAXIMUM_ELAPSED_TIME,
            dtime - effective_time
        )
        dispatch_handler(instance, effective_time, dropped_time, movement)
    end

    local function step_fixed(instance, dtime, movement)
        local calculation = fixed_step and fixed_step.calculate(
            instance.definition.fixed_step,
            instance.fixed_accumulator,
            dtime
        )
        if not calculation then
            disable(instance, "step", "invalid_step_time")
            return
        end

        instance.fixed_accumulator = calculation.remainder
        collision_snapshot.merge(instance.pending_movement, movement)
        if calculation.substeps == 0 then
            return
        end

        local fresh_movement = instance.pending_movement
        fresh_movement.fresh = true
        instance.pending_movement = collision_snapshot.empty(false)
        for index = 1, calculation.substeps do
            local substep_movement = collision_snapshot.empty(false)
            local dropped_time = 0
            if index == 1 then
                substep_movement = fresh_movement
                dropped_time = calculation.dropped_time
            end
            if not dispatch_handler(
                instance,
                instance.definition.fixed_step.interval,
                dropped_time,
                substep_movement
            ) then
                return
            end
        end
    end

    local function step_instance(instance, dtime, moveresult)
        if type(dtime) ~= "number" or dtime ~= dtime or
            dtime == math.huge or dtime == -math.huge or dtime < 0 then
            disable(instance, "step", "invalid_step_time")
            return
        end

        local movement = collision_snapshot.copy(moveresult)
        if not movement then
            disable(instance, "step", "collision_data_failure")
            return
        end

        if instance.definition.fixed_step then
            step_fixed(instance, dtime, movement)
        else
            step_native(instance, dtime, movement)
        end
    end

    function controller_runtime.create_prototype(owner, entity_name, definition)
        local initial_properties = {}
        for key, value in next, definition.properties do
            initial_properties[key] = value
        end
        initial_properties.static_save = definition.persistence_adapter ~= nil
        local prototype = {
            initial_properties = initial_properties,
            on_activate = function(self, staticdata, dtime_s)
                local instance = create_instance(
                    owner,
                    entity_name,
                    definition,
                    rawget(self, "object")
                )
                rawset(self, "_easier_controller_state", instance)
                activate_instance(instance, staticdata, dtime_s)
            end,
            on_deactivate = function(self)
                local instance = rawget(self, "_easier_controller_state")
                if instance then
                    instance.active = false
                    rawset(self, "_easier_controller_state", nil)
                end
            end,
            on_step = function(self, dtime, moveresult)
                local instance = rawget(self, "_easier_controller_state")
                if instance and instance.active then
                    step_instance(instance, dtime, moveresult)
                end
            end,
        }
        if definition.persistence_adapter then
            prototype.get_staticdata = function(self)
                local instance = rawget(self, "_easier_controller_state")
                if not instance then
                    return definition.persistence_adapter:initial_serialized()
                end
                return save_instance(instance)
            end
        end
        return prototype
    end

    return controller_runtime
end
