<p align="center">
  <img src="EasyLib.png" alt="EasyLib" width="420">
</p>

# EasyLib

EasyLib is an Experimental, game-independent Luanti library for building
dependable server mods with smaller, validated contracts.

EasyLib is the public project name. Its Luanti dependency mod and sole Lua global
remain named `easier` so existing consumers keep the same runtime contract. The
library targets Luanti 5.16.1 and the pinned current-master revision, uses public
server-side Lua APIs, works with mod security enabled, and remains compatible with
Lua 5.1 and LuaJIT.

Development remains server-first. After the server library milestones, EasyLib
will add a separately installed optional client companion; the current server
package neither contains nor depends on client-side code.

## What it provides

- owner-bound mod contexts with explicit required and optional capabilities,
- validated, namespaced node definitions,
- validated, visible owner-namespaced craftitem definitions,
- validated permanent owner-bound shapeless recipes,
- protected persistent storage crates with typed rename UI,
- typed formspec views and bounded player sessions,
- owned text status indicators with explicit HUD reconciliation and safe removal,
- composable player physics profiles with removable lifecycle tokens,
- explicit active-player controls with copied edges and bounded combined impulses,
- static environmental player volumes with inclusive sampled membership and
  composable same-owner profiles,
- collision-aware physical entity controllers with optional bounded fixed logical
  cadence and opt-in versioned persistence,
- reusable owner-bound entity behavior components with explicit ordered
  composition and isolated controller frames,
- read-only public handles and stable, payload-safe diagnostics.

Direct Luanti APIs remain available whenever a consumer needs behavior outside
EasyLib's deliberately bounded helpers.

## Install

Clone or download this repository into a Luanti mod directory. Naming the folder
`easier` keeps the on-disk package name obvious:

```sh
git clone https://github.com/Evansch0/EasyLib.git easier
```

Enable the `easier` mod. A consumer mod then declares the dependency in its own
`mod.conf`:

```ini
depends = easier
```

## Quick start

Call `easier.mod` during the consumer mod's own load and pass that consumer's
exact technical mod name:

```lua
local mod = easier.mod("example", {
    requires = { "get_modnames_load_order" },
})

mod.nodes.register("block", {
    description = "Validated block",
    tiles = { "[fill:16x16:#6f4b2a" },
})

local fragment_name = mod.items.craftitem("fragment", {
    description = "Recipe fragment",
    inventory_image = "[fill:16x16:#c7d5e0",
})

local token_name = mod.items.craftitem("token", {
    description = "Validated token",
    inventory_image = "[fill:16x16:#47a3ff",
    groups = { token = 1 },
    stack_max = 16,
})

mod.items.shapeless({
    output = token_name,
    count = 2,
    ingredients = { fragment_name, fragment_name },
})

local low_gravity = mod.physics.players.profile({
    gravity = 0.35,
    jump = 1.4,
})

mod.physics.players.volume({
    min = { x = -8, y = 0, z = -8 },
    max = { x = 8, y = 12, z = 8 },
    profile = low_gravity,
})
```

The context validates the loading mod's identity and requested capabilities.
Definitions are copied and checked before they cross the engine boundary.

## Show a text status

Define a style during load, then show and update it for an exact connected
player:

```lua
local objective = mod.ui.status({
    position = { x = 0.5, y = 0.08 },
    color = 0x00FFFF,
    style = 1,
})

local indicator = objective.show(player, "Objective ready")
indicator.set("Objective active")
indicator.remove()
```

EasyLib tracks a private owner marker, verifies it before every HUD mutation,
repairs missing or drifted owned state on explicit calls, and never changes a
recycled foreign ID. Active state is server-side lifecycle state, not proof that
the client rendered the element.

## Compose entity behavior

Create components during the consumer mod's load, then use the composed function
as an ordinary entity state handler:

```lua
local cruise = mod.entities.component({
    step = function(frame)
        return {
            velocity = { x = 1, y = frame.velocity.y, z = 0 },
        }
    end,
})

local stop_on_floor = mod.entities.component({
    step = function(frame)
        if frame.movement.fresh and frame.movement.touching_ground then
            return {
                state = "parked",
                velocity = { x = 0, y = 0, z = 0 },
            }
        end
    end,
})

local moving = mod.entities.compose({ cruise, stop_on_floor })
```

A composition accepts one through eight distinct same-owner handles. Components
run in declared order, each receives a separate copy of the original frame, and
the later component replaces an earlier value only when both return the same
command field.

## Documentation

The new manual and API reference will live at the
[EasyLib wiki](https://easylib.wikioasis.org/). The source repository is
[Evansch0/EasyLib](https://github.com/Evansch0/EasyLib).

The public repository intentionally contains the distributable library, package
metadata, logo, license, and lightweight syntax CI. Development harnesses, local
engine checkouts, and wiki source are maintained separately.

## CI scope

Basic CI parses the shipped Lua files with Lua 5.1. It does not download or build
Luanti, run a version matrix, publish artifacts, or execute the private development
test harness.

## Compatibility and stability

The current public API is Experimental. Breaking changes require clear migration
guidance, but stability is not promised until a later release phase. EasyLib does
not replace Luanti, monkey-patch `core`, or claim client-side capabilities that
ordinary server-side Lua cannot provide.

## License

Project-original EasyLib code and assets are dedicated under
[CC0 1.0 Universal](LICENSE), SPDX identifier `CC0-1.0`. Luanti and other
third-party material retain their own licenses and are outside that scope.
