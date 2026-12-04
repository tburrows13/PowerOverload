-- Turns the transformers registered with PowerOverload.register_transformer
-- (including Power Overload's own) into a mod-data prototype that the control
-- stage reads. Runs in data-final-fixes so that every registration made in
-- data.lua or data-updates.lua has been seen.

require "__PowerOverload__/registry"

local DEFAULT_INTERFACE_IN = "po-transformer-interface-hidden-in"
local TEMPLATE_INTERFACE_OUT = "po-transformer-interface-hidden-out"

local interfaces = data.raw["electric-energy-interface"]

-- Creates a hidden output interface for a transformer that did not bring its own
---@param transformer data.PowerSwitchPrototype
---@param priority string
---@return string
local function generate_interface_out(transformer, priority)
  local name = "po-transformer-interface-hidden-out-" .. transformer.name
  if not interfaces[name] then
    local interface = table.deepcopy(interfaces[TEMPLATE_INTERFACE_OUT])
    interface.name = name
    -- Named after the transformer so it shows up as its own line in the
    -- electric network overview
    interface.localised_name = transformer.localised_name or {"entity-name." .. transformer.name}
    if transformer.icons then
      interface.icons = table.deepcopy(transformer.icons)
    elseif transformer.icon then
      interface.icons = {{icon = transformer.icon, icon_size = transformer.icon_size or 64}}
    end
    interface.energy_source.usage_priority = priority
    data:extend{interface}
  end
  return name
end

local transformers = {}
for name, def in pairs(PowerOverload.get_registered_transformers()) do
  local transformer = data.raw["power-switch"][name]
  local interface_in = def.interface_in or DEFAULT_INTERFACE_IN
  local interface_out = def.interface_out
  if not transformer then
    log("PowerOverload: skipping registered transformer " .. name .. ": no power-switch prototype with that name")
  elseif not interfaces[interface_in] then
    log("PowerOverload: skipping registered transformer " .. name .. ": no electric-energy-interface named " .. interface_in)
  elseif interface_out and not interfaces[interface_out] then
    log("PowerOverload: skipping registered transformer " .. name .. ": no electric-energy-interface named " .. interface_out)
  else
    interface_out = interface_out or generate_interface_out(transformer, def.priority or "secondary-output")
    transformers[name] = {
      interface_in = interface_in,
      interface_out = interface_out,
    }
  end
end

data:extend{{
  type = "mod-data",
  name = "power-overload-transformers",
  data_type = "PowerOverload.transformers",
  data = transformers,
}}
