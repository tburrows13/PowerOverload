# Power Overload
## Features
- Power poles may explode if their network's total consumption goes over the maximum consumption for that power pole type
- Separate your network into subnetworks using transformers, but ensure that each subnetwork does not get too large!
    - You will usually want your subnetworks to only contain one type of power pole, so power poles of different types no longer automatically connect to each other
    - Added a new "Toggle automatic pole connections" shortcut (`Alt + P`), useful for temporarily disabling all automatic connections
    - Transformers are only 98% efficient (this can be changed in settings)
- New 4th tier power pole with very long range, high maximum power consumption, but no supply area
- High energy interface that only provides electricity on one side for supplying any (primarily modded) buildings with very high power requirements
- Four tiers of fuses which have a lower max consumption than the corresponding electric pole and are more likely to explode when overloaded
- Each type of pole has a fully configurable maximum power consumption
- Modes of destruction:
    - Destroy _(default)_: Poles are destroyed (each pole checked on average every 5 seconds)
    - Damage: Poles are damaged (each pole receives damage of `(consumption / max_consumption - 0.95) * 10` applied on average once a second)
    - Catch fire: Poles catch fire, damaging surrounding entities (each pole is set on fire if `consumption / max_consumption + 0.01) * math.random() > 1` applied on average every 10 seconds)
    - Nothing: Nothing happens. Use temporarily when adding the mod to an existing save so that the necessary adjustments can be made first.

## Tips
- You'll want to have a central 'spine' of higher tier poles. Use transformers to branch off it into subnetworks containing lower tier poles
- Don't forget the vanilla methods of removing wires:
    - `Shift + Click` on a power pole to remove all wires
    - 'Connect' two connected poles with copper cable to disconnect them
- Useful mods:
    - [Wire Shortcut X](https://mods.factorio.com/mod/WireShortcutX) for easier connecting and disconnecting of wires
    - [Rate Calculator](https://mods.factorio.com/mod/RateCalculator) for ensuring that a subnetworks' power requirements are not too large

## Compatibility
- Poles from the following mods are supported:
    - [AAI Industry](https://mods.factorio.com/mod/aai-industry)
    - [Space Exploration](https://mods.factorio.com/mod/space-exploration)
    - [Krastorio 2](https://mods.factorio.com/mod/Krastorio2)
    - [Industrial Revolution 2/3](https://mods.factorio.com/mod/IndustrialRevolution3)
    - [Bob's Power](https://mods.factorio.com/mod/bobpower)
    - [Bio Industries](https://mods.factorio.com/mod/Bio_Industries)
    - [Cargo Ships](https://mods.factorio.com/mod/cargo-ships)
    - [Advanced Electric](https://mods.factorio.com/mod/Advanced_Electric)
    - [Advanced Substation](https://mods.factorio.com/mod/AdvancedSubstation)
    - [Omnienergy](https://mods.factorio.com/mod/omnimatter_energy)
    - [FactorioExtended Plus-Power](https://mods.factorio.com/mod/FactorioExtended-Plus-Power)
    - [Factorio Plus Plus](https://mods.factorio.com/mod/fpp)
    - [Large Electric Pole](https://mods.factorio.com/mod/fixLargeElectricPole)
    - [Lighted Electric Poles +](https://mods.factorio.com/mod/LightedPolesPlus)
    - [Pyanodons Alternative Energy](https://mods.factorio.com/mod/pyalternativeenergy) (also adds a Nexelit fuse)
- When the following mods are loaded, the default maximum consumptions are increased:
    - [Krastorio 2](https://mods.factorio.com/mod/Krastorio2)
    - [Pyanodons Coal Processing](https://mods.factorio.com/mod/pycoalprocessing)
- Most recipes are generated dynamically and so should be balanced no matter which mod is installed
- Angel's and 248k do not add any extra power poles, so should work. Nullius and 5Dim's are not supported
- If you would like support for a particular mod, let me know. Since I haven't played many other mods, balance suggestions would be helpful

## For modders
Other mods can register electric poles for Power Overload to manage without needing direct compatibility changes here. Add an optional dependency on Power Overload, then register poles during `settings.lua` or `settings-updates.lua`:

```lua
if mods["PowerOverload"] then
  require("__PowerOverload__/registry")

  PowerOverload.register_pole{
    name = "my-electric-pole",
    default = "4GW"
  }
end
```

Power Overload will create a startup setting named `power-overload-max-power-my-electric-pole` and use that setting for tooltips and runtime overload handling if the prototype exists.

### Transformers
Mods can add their own transformers. Each one is a `power-switch` prototype; Power Overload creates its hidden poles and energy interfaces and handles it like its own transformers. Register it during `data.lua` or `data-updates.lua` (not `data-final-fixes.lua`):

```lua
if mods["PowerOverload"] then
  require("__PowerOverload__/registry")

  -- Power Overload generates a hidden output interface with this priority, named
  -- after the transformer so it shows up as its own line in the electric network overview
  PowerOverload.register_transformer{
    name = "my-transformer",
    priority = "primary-output",  -- "primary-output", "secondary-output" (default) or "tertiary"
  }

  -- Or bring your own electric-energy-interface prototypes
  PowerOverload.register_transformer{
    name = "my-other-transformer",
    interface_in = "my-transformer-interface-in",  -- Optional, defaults to Power Overload's
    interface_out = "my-transformer-interface-out",
  }
end
```

Your own interfaces should be copies of `po-transformer-interface-hidden-in` / `po-transformer-interface-hidden-out`, changing only the name, `localised_name`, icons and `usage_priority`.

### Remote interface
At runtime, `remote.call("power-overload", ...)` offers the following. Transformers can be given either as their `unit_number` or as the transformer entity. Powers are in watts.

| Function | Description |
| --- | --- |
| `get_interface_version()` | Currently `1`; increases when functions are added |
| `set_transformer_limit(transformer, watts)` | Caps the transformer's throughput. It keeps adapting to demand, but never above `watts`. `nil` clears the limit. Returns `false` if there is no such transformer |
| `get_transformer_limit(transformer)` | The limit in watts, or `nil` |
| `get_transformers()` | Every transformer, as `unit_number -> entity` |
| `get_transformer(transformer)` | A table with `entity`, `unit_number`, `enabled`, `network_name`, `network_color`, `limit`, `capacity` (current buffer, W), `power_input` and `power_output` (last tick, W; the difference is the efficiency loss), `input_network_id` and `output_network_id`. `nil` if there is no such transformer |
| `set_transformer_network_name(transformer, name)` | Renames the transformer's output network |
| `set_transformer_network_color(transformer, color)` | Recolours it. Accepts `{r=, g=, b=}` or `{r, g, b}`, 0-1 or 0-255 |
| `get_pole_max_consumption(pole_name, quality_name?)` | Configured maximum consumption of a pole (quality defaults to `normal`), or `nil` if Power Overload does not manage it |
| `get_events()` | Custom event ids: `on_pole_overloaded` |

`on_pole_overloaded` is raised just before an overloaded pole is destroyed, damaged or set on fire (depending on the map setting), with `entity`, `consumption`, `max_consumption` and `action` (`"destroy"`, `"damage"` or `"fire"`). The pole is still valid; if a handler removes it, Power Overload skips its own action.

```lua
local function register_events()
  if remote.interfaces["power-overload"] then
    local events = remote.call("power-overload", "get_events")
    script.on_event(events.on_pole_overloaded, function(event)
      game.print(event.entity.name .. " overloaded at " .. math.floor(event.consumption / 1000000) .. "MW")
    end)
  end
end
script.on_init(register_events)
script.on_load(register_events)
```

## Performance
At the current level of optimisation, you should expect to be able to maintain 60UPS well into the hundreds of science-per-minute.
As such, it works particularly well with smaller overhaul mods like Krastorio 2 and Industrial Revolution 2. Late-game Space Exploration or Pyanodons will likely run into UPS issues, although I do have future plans for further optimisation.

## Graphics
Thanks to busdriver4 for creating the amazing fuse and transformer graphics!

---

You can help by translating this mod into your language using [CrowdIn](https://crowdin.com/project/factorio-mods-localization). Any translations made will be included in the next release.
If you've been using this mod, I'd love to see some screenshots or saves from your playthrough.
If you have any bug reports, feedback, or balance suggestions, please let me know through the [Discussion page](https://mods.factorio.com/mod/PowerOverload/discussion) or by [opening an issue](https://github.com/enrik-0/PowerOverload/issues) on GitHub.
