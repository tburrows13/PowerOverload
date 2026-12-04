PowerOverload = PowerOverload or {}

local registered_poles = PowerOverload.registered_poles or {}
PowerOverload.registered_poles = registered_poles

function PowerOverload.register_pole(def)
  if type(def) ~= "table" then
    log("PowerOverload.register_pole expected a table")
    return
  end

  if type(def.name) ~= "string" then
    log("PowerOverload.register_pole expected def.name to be a string")
    return
  end

  if type(def.default) ~= "string" then
    log("PowerOverload.register_pole expected def.default to be a string for " .. def.name)
    return
  end

  if registered_poles[def.name] then
    log("PowerOverload pole registration for " .. def.name .. " overwritten")
  end

  registered_poles[def.name] = {
    default = def.default,
  }
end

function PowerOverload.get_registered_poles()
  return registered_poles
end

-- Transformers ----------------------------------------------------------------
-- Registered during the data stage (data.lua or data-updates.lua). In
-- data-final-fixes Power Overload validates them, generates any missing output
-- interface and passes the list to the control stage through a mod-data
-- prototype.

local registered_transformers = PowerOverload.registered_transformers or {}
PowerOverload.registered_transformers = registered_transformers

local valid_priorities = {
  ["primary-output"] = true,
  ["secondary-output"] = true,
  ["tertiary"] = true,
}

---@class PowerOverloadTransformerDefinition
---@field name string  -- A power-switch prototype
---@field interface_in string?  -- electric-energy-interface drawing from the input network. Defaults to Power Overload's own
---@field interface_out string?  -- electric-energy-interface feeding the output network. Generated if omitted
---@field priority ("primary-output"|"secondary-output"|"tertiary")?  -- Priority of the generated output interface. Default "secondary-output"

---@param def PowerOverloadTransformerDefinition
function PowerOverload.register_transformer(def)
  if type(def) ~= "table" then
    log("PowerOverload.register_transformer expected a table")
    return
  end

  if type(def.name) ~= "string" then
    log("PowerOverload.register_transformer expected def.name to be a string")
    return
  end

  for _, key in pairs({"interface_in", "interface_out"}) do
    if def[key] ~= nil and type(def[key]) ~= "string" then
      log("PowerOverload.register_transformer expected def." .. key .. " to be a string or nil for " .. def.name)
      return
    end
  end

  if def.priority ~= nil and not valid_priorities[def.priority] then
    log("PowerOverload.register_transformer expected def.priority to be primary-output, secondary-output or tertiary for " .. def.name)
    return
  end

  if registered_transformers[def.name] then
    log("PowerOverload transformer registration for " .. def.name .. " overwritten")
  end

  registered_transformers[def.name] = {
    interface_in = def.interface_in,
    interface_out = def.interface_out,
    priority = def.priority,
  }
end

function PowerOverload.get_registered_transformers()
  return registered_transformers
end

return PowerOverload
