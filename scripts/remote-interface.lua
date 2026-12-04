-- Remote interface for other mods: remote.call("power-overload", <function>, ...)
-- Documented in the README ("For modders"). Transformers can be referred to by
-- their unit_number or by the transformer entity itself.

-- Raised just before an overloaded pole is destroyed, damaged or set on fire.
-- Event data: entity, consumption (W), max_consumption (W), action ("destroy"|"damage"|"fire")
on_pole_overloaded_event = script.generate_event_name()

local INTERFACE_VERSION = 1

---@param target UnitNumber|LuaEntity
---@return TransformerData?
local function get_transformer_parts(target)
  local unit_number = target
  if type(target) ~= "number" then
    if not (target and target.object_name == "LuaEntity" and target.valid) then return nil end
    unit_number = target.unit_number
  end
  local transformer_parts = storage.transformers[unit_number]
  if transformer_parts and transformer_parts.transformer and transformer_parts.transformer.valid then
    return transformer_parts
  end
  return nil
end

---@param value any
---@return boolean
local function is_finite_number(value)
  return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function efficiency()
  return storage.global_settings["power-overload-transformer-efficiency"]
end

---@param transformer_parts TransformerData
local function transformer_info(transformer_parts)
  local entity = transformer_parts.transformer
  local interface_in = transformer_parts.interface_in
  local pole_in = transformer_parts.pole_in
  local pole_out = transformer_parts.pole_out
  local last_input = transformer_parts.last_input or 0
  local color = transformer_parts.color
  return {
    entity = entity,
    unit_number = entity.unit_number,
    enabled = entity.power_switch_state,
    network_name = transformer_parts.name,
    network_color = color and {r = color.r, g = color.g, b = color.b, a = 1},
    limit = transformer_parts.limit,
    capacity = (interface_in and interface_in.valid) and interface_in.electric_buffer_size * 60 or 0,
    power_input = last_input * 60,
    power_output = last_input * efficiency() * 60,
    input_network_id = pole_in and pole_in.valid and pole_in.electric_network_id or nil,
    output_network_id = pole_out and pole_out.valid and pole_out.electric_network_id or nil,
  }
end

remote.add_interface("power-overload", {
  ---@return integer
  get_interface_version = function()
    return INTERFACE_VERSION
  end,

  -- Custom event ids, to be used with script.on_event
  get_events = function()
    return {
      on_pole_overloaded = on_pole_overloaded_event,
    }
  end,

  -- Caps a transformer's throughput. Power Overload keeps resizing its buffer to
  -- match demand but never above watts. nil clears the limit.
  ---@param target UnitNumber|LuaEntity
  ---@param watts number?
  ---@return boolean  -- false if there is no such transformer
  set_transformer_limit = function(target, watts)
    if watts ~= nil and not (is_finite_number(watts) and watts >= 0) then
      error("power-overload set_transformer_limit: watts must be a finite number >= 0, or nil to clear the limit")
    end
    local transformer_parts = get_transformer_parts(target)
    if not transformer_parts then return false end
    transformer_parts.limit = watts
    return true
  end,

  ---@param target UnitNumber|LuaEntity
  ---@return number?  -- Watts, or nil if there is no limit
  get_transformer_limit = function(target)
    local transformer_parts = get_transformer_parts(target)
    return transformer_parts and transformer_parts.limit
  end,

  -- All transformers managed by Power Overload, as unit_number -> entity
  ---@return table<UnitNumber, LuaEntity>
  get_transformers = function()
    local result = {}
    for unit_number, transformer_parts in pairs(storage.transformers) do
      local entity = transformer_parts.transformer
      if entity and entity.valid then
        result[unit_number] = entity
      end
    end
    return result
  end,

  -- Current state of a transformer, or nil if there is no such transformer.
  -- Powers are in watts and measured on the last tick.
  ---@param target UnitNumber|LuaEntity
  get_transformer = function(target)
    local transformer_parts = get_transformer_parts(target)
    return transformer_parts and transformer_info(transformer_parts)
  end,

  ---@param target UnitNumber|LuaEntity
  ---@param name string
  ---@return boolean
  set_transformer_network_name = function(target, name)
    if type(name) ~= "string" then
      error("power-overload set_transformer_network_name: name must be a string")
    end
    local transformer_parts = get_transformer_parts(target)
    if not transformer_parts then return false end
    transformer_parts.name = name
    mark_identity_dirty()
    refresh_transformer_gui(transformer_parts.transformer)
    return true
  end,

  -- Accepts {r=, g=, b=} or {r, g, b}, with channels 0-1 or 0-255 like Factorio's own colours
  ---@param target UnitNumber|LuaEntity
  ---@param color Color
  ---@return boolean
  set_transformer_network_color = function(target, color)
    if type(color) ~= "table" then
      error("power-overload set_transformer_network_color: color must be a table")
    end
    local r, g, b = color.r or color[1], color.g or color[2], color.b or color[3]
    if not (is_finite_number(r) and is_finite_number(g) and is_finite_number(b)) then
      error("power-overload set_transformer_network_color: color needs numeric r, g and b")
    end
    if r > 1 or g > 1 or b > 1 then
      r, g, b = r / 255, g / 255, b / 255
    end
    local function clamp(value) return math.min(1, math.max(0, value)) end
    local transformer_parts = get_transformer_parts(target)
    if not transformer_parts then return false end
    transformer_parts.color = {r = clamp(r), g = clamp(g), b = clamp(b), a = 1}
    mark_identity_dirty()
    refresh_transformer_gui(transformer_parts.transformer)
    return true
  end,

  -- Configured maximum consumption of a pole prototype in watts, or nil if
  -- Power Overload does not manage that pole
  ---@param pole_name string
  ---@param quality_name string?  -- Defaults to "normal"
  ---@return number?
  get_pole_max_consumption = function(pole_name, quality_name)
    local per_quality = storage.max_consumptions and storage.max_consumptions[pole_name]
    local max_consumption = per_quality and per_quality[quality_name or "normal"]
    -- Stored with 1% leeway; report the configured value
    return max_consumption and max_consumption / 1.01
  end,
})
