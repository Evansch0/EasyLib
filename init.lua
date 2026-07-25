local engine = rawget(_G, "core")
local mod_path = engine.get_modpath("easier")

local function load_module(relative_path)
    return dofile(mod_path .. "/" .. relative_path)
end

local diagnostics = load_module("lib/internal/diagnostics.lua")()
local validation = load_module("lib/internal/validation.lua")(diagnostics)
local capabilities = load_module("lib/internal/capabilities.lua")(
    engine,
    diagnostics
)
local read_only = load_module("lib/internal/read_only.lua")(diagnostics)
local definition_copy = load_module("lib/internal/definition_copy.lua")
local state_shape = load_module("lib/internal/state_shape.lua")
local state_codec = load_module("lib/internal/state_codec.lua")(state_shape)
local motion_vector = load_module("lib/entity/motion_vector.lua")
local entity_command = load_module("lib/entity/entity_command.lua")(motion_vector)
local controller_frame = load_module("lib/entity/controller_frame.lua")(
    motion_vector
)
local component_definition = load_module(
    "lib/entity/component_definition.lua"
)(diagnostics)
local component_composer = load_module("lib/entity/component_composer.lua")(
    controller_frame,
    entity_command
)
local component_registry = load_module("lib/entity/component_registry.lua")(
    engine,
    diagnostics,
    component_definition,
    component_composer,
    read_only
)
local fixed_step = load_module("lib/entity/fixed_step.lua")
local collision_snapshot = load_module("lib/entity/collision_snapshot.lua")(
    motion_vector
)
local entity_definition = load_module("lib/entity/entity_definition.lua")(
    diagnostics,
    definition_copy,
    motion_vector
)
local controller_persistence = load_module(
    "lib/entity/controller_persistence.lua"
)(state_codec)
local controller_runtime = load_module("lib/entity/controller_runtime.lua")(
    engine,
    motion_vector,
    collision_snapshot,
    fixed_step,
    entity_command
)
local entity_registry = load_module("lib/entity/entity_registry.lua")(
    engine,
    diagnostics,
    entity_definition,
    controller_runtime,
    motion_vector,
    read_only,
    controller_persistence,
    component_registry
)
local player_lifecycle = load_module("lib/internal/player_lifecycle.lua")(engine)
local globalstep_dispatcher = load_module(
    "lib/internal/globalstep_dispatcher.lua"
)(engine)
local player_profile_definition = load_module(
    "lib/physics/player_profile_definition.lua"
)(diagnostics)
local player_profile_runtime = load_module(
    "lib/physics/player_profile_runtime.lua"
)(
    engine,
    player_profile_definition,
    player_lifecycle
)
local player_profile_registry = load_module(
    "lib/physics/player_profile_registry.lua"
)(
    engine,
    diagnostics,
    player_profile_definition,
    player_profile_runtime,
    read_only
)
local player_control_definition = load_module(
    "lib/physics/player_control_definition.lua"
)(diagnostics)
local player_control_runtime = load_module(
    "lib/physics/player_control_runtime.lua"
)(
    engine,
    player_lifecycle,
    globalstep_dispatcher
)
local player_control_registry = load_module(
    "lib/physics/player_control_registry.lua"
)(
    engine,
    diagnostics,
    player_control_definition,
    player_control_runtime,
    read_only
)
local player_volume_definition = load_module(
    "lib/physics/player_volume_definition.lua"
)(diagnostics, player_profile_registry)
local player_volume_runtime = load_module(
    "lib/physics/player_volume_runtime.lua"
)(
    engine,
    player_lifecycle,
    globalstep_dispatcher,
    player_profile_runtime
)
local player_volume_registry = load_module(
    "lib/physics/player_volume_registry.lua"
)(
    engine,
    diagnostics,
    player_volume_definition,
    player_volume_runtime,
    read_only
)
local player_registry = load_module("lib/physics/player_registry.lua")(
    player_profile_registry,
    player_control_registry,
    player_volume_registry
)
local content_definition = load_module(
    "lib/content/content_definition.lua"
)(
    diagnostics,
    definition_copy
)
local node_definition = load_module("lib/content/node_definition.lua")(
    diagnostics,
    content_definition
)
local node_registry = load_module("lib/content/node_registry.lua")(
    engine,
    diagnostics,
    node_definition
)
local craftitem_definition = load_module(
    "lib/content/craftitem_definition.lua"
)(diagnostics, content_definition)
local recipe_definition = load_module(
    "lib/content/recipe_definition.lua"
)(diagnostics)
local recipe_registry = load_module("lib/content/recipe_registry.lua")(
    engine,
    diagnostics,
    recipe_definition
)
local item_registry = load_module("lib/content/item_registry.lua")(
    engine,
    diagnostics,
    craftitem_definition,
    recipe_registry
)
local session_data = load_module("lib/ui/session_data.lua")
local view_factory = load_module("lib/ui/view_factory.lua")(diagnostics)
local formspec_compiler = load_module("lib/ui/formspec_compiler.lua")(engine)
local screen_definition = load_module("lib/ui/screen_definition.lua")(
    diagnostics
)
local session_router = load_module("lib/ui/session_router.lua")(
    engine,
    session_data,
    read_only,
    player_lifecycle
)
local screen_registry = load_module("lib/ui/screen_registry.lua")(
    engine,
    diagnostics,
    session_data,
    view_factory,
    formspec_compiler,
    screen_definition,
    session_router,
    read_only
)
local status_definition = load_module("lib/ui/status_definition.lua")(
    diagnostics
)
local status_runtime = load_module("lib/ui/status_runtime.lua")(
    engine,
    status_definition,
    player_lifecycle
)
local status_registry = load_module("lib/ui/status_registry.lua")(
    engine,
    diagnostics,
    status_definition,
    status_runtime,
    read_only
)
local ui_registry = load_module("lib/ui/ui_registry.lua")(
    screen_registry,
    status_registry
)
local access_policy = load_module("lib/world/access_policy.lua")(engine)
local node_state_store = load_module("lib/world/node_state_store.lua")(
    engine,
    state_codec
)
local crate_definition = load_module("lib/content/crate_definition.lua")(
    diagnostics,
    node_definition
)
local crate_runtime = load_module("lib/content/crate_runtime.lua")(
    engine,
    access_policy,
    node_state_store
)
local crate_registry = load_module("lib/content/crate_registry.lua")(
    engine,
    diagnostics,
    crate_definition,
    node_registry,
    screen_registry,
    crate_runtime
)
local context_factory = load_module("lib/api/context.lua")(
    node_registry,
    ui_registry,
    crate_registry,
    player_registry,
    entity_registry,
    item_registry
)
local context_registry = load_module("lib/foundation/context_registry.lua")(
    engine,
    diagnostics,
    validation,
    capabilities,
    read_only,
    context_factory
)
local foundation = load_module("lib/api/foundation.lua")(
    context_registry,
    read_only
)

rawset(_G, "easier", foundation)
