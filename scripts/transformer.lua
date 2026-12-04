---@class TransformerData
---@field transformer LuaEntity
---@field surface LuaSurface
---@field transformer_surface LuaSurface
---@field force LuaForce
---@field position_in MapPosition
---@field position_out MapPosition
---@field pole_in LuaEntity?
---@field pole_in_alt LuaEntity?
---@field interface_in LuaEntity?
---@field pole_out LuaEntity?
---@field pole_out_alt LuaEntity?
---@field interface_out LuaEntity?
---@field bucket number
---@field saturated_delivery double?  -- Energy given to the output on the last transfer, if it had run dry
---@field name string  -- Player-facing name of the output (downstream) network
---@field color Color  -- Colour used to draw the output network on the map
---@field limit double?  -- Maximum throughput (W) set by another mod through the remote interface
---@field last_input double?  -- Energy (J) taken from the input network on the last tick

---@class TransformerType
---@field interface_in string
---@field interface_out string

-- Every transformer prototype, registered during the data stage with
-- PowerOverload.register_transformer (Power Overload's own included).
local transformer_mod_data = prototypes.mod_data["power-overload-transformers"]
---@type table<string, TransformerType>
transformer_types = transformer_mod_data and transformer_mod_data.data or {}

---@type string[]  Sorted so that anything built from it is deterministic
transformer_names = {}
---@type table<string, true>  Hidden interfaces used by transformers, input and output
transformer_interface_names = {}
---@type table<string, true>  Hidden interfaces drawing from transformers' input networks
transformer_interface_in_names = {}
for name, transformer_type in pairs(transformer_types) do
  table.insert(transformer_names, name)
  transformer_interface_names[transformer_type.interface_in] = true
  transformer_interface_names[transformer_type.interface_out] = true
  transformer_interface_in_names[transformer_type.interface_in] = true
end
table.sort(transformer_names)

---@param name string
---@return boolean
function is_transformer_name(name)
  return transformer_types[name] ~= nil
end

-- Picks a random name from the same backer-name pool the game uses for train
-- stops, locomotives, radars, etc.
---@return string
function pick_network_name()
  local backer_names = game.backer_names
  local count = #backer_names
  if count > 0 then
    return backer_names[math.random(count)]
  end
  return "Network"
end

-- Deterministic colour from the transformer's unit_number so adjacent
-- transformers tend to differ and the colour is stable across reloads.
---@param unit_number UnitNumber
---@return Color
function pick_network_color(unit_number)
  local palette = shared.network_color_palette
  local entry = palette[(unit_number % #palette) + 1]
  return {r = entry.r, g = entry.g, b = entry.b, a = 1}
end

-- Ensures a transformer entry has a name and colour (used for new transformers
-- and to backfill saves created before this feature existed).
---@param transformer_parts TransformerData
---@param unit_number UnitNumber
function ensure_transformer_identity(transformer_parts, unit_number)
  if not transformer_parts.name then
    transformer_parts.name = pick_network_name()
  end
  if not transformer_parts.color then
    transformer_parts.color = pick_network_color(unit_number)
  end
end

-- Returns the electric_network_id of the transformer's output (downstream)
-- network, or nil if the output pole is not currently valid.
---@param transformer_parts TransformerData
---@return ElectricNetworkID?
function get_transformer_output_network_id(transformer_parts)
  local pole_out = transformer_parts.pole_out
  if pole_out and pole_out.valid then
    return pole_out.electric_network_id
  end
  return nil
end

---@param transformer_entity LuaEntity
---@param old_transformer_parts table?  -- For migration only
function create_transformer(transformer_entity, old_transformer_parts)

  local surface = transformer_entity.surface
  local transformer_surface = game.get_surface(surface.name .. "-transformer")
  if not transformer_surface then
    game.print("Transformer surface missing. Please report this at https://mods.factorio.com/mod/PowerOverload/discussion")
    return
  end

  local position = transformer_entity.position
  local position_in = {position.x - 0.6, position.y}
  local position_out = {position.x + 0.6, position.y}

  local transformer_parts = {
    transformer = transformer_entity,
    surface = surface,
    transformer_surface = transformer_surface,
    force = transformer_entity.force,
    position_in = position_in,
    position_out = position_out,
    bucket = transformer_entity.unit_number % 600
  }

  storage.transformers[transformer_entity.unit_number] = transformer_parts

  transformer_entity.power_switch_state = true
  script.register_on_object_destroyed(transformer_entity)

  if old_transformer_parts then  -- Migration
    transformer_parts.pole_in = old_transformer_parts.pole_in
    transformer_parts.pole_in_alt = old_transformer_parts.pole_in_alt
    transformer_parts.interface_in = old_transformer_parts.interface_in
    transformer_parts.pole_out = old_transformer_parts.pole_out
    transformer_parts.pole_out_alt = old_transformer_parts.pole_out_alt
    transformer_parts.interface_out = old_transformer_parts.interface_out
    transformer_parts.name = old_transformer_parts.name
    transformer_parts.color = old_transformer_parts.color
  end

  ensure_transformer_identity(transformer_parts, transformer_entity.unit_number)

  -- Creates all the extra entities
  revive_ghost_poles(transformer_parts)
  check_transformer_poles(transformer_parts)
  check_transformer_interfaces(transformer_parts)
end

---@param transformer_parts TransformerData
function revive_ghost_poles(transformer_parts)
  -- Called on transformer creation
  local surface = transformer_parts.surface
  local bounding_box = transformer_parts.transformer.bounding_box

  local pole_in_ghost = surface.find_entities_filtered{area = bounding_box, ghost_name = "po-hidden-electric-pole-in", limit = 1}[1]
  if pole_in_ghost then
    local _, pole_in = pole_in_ghost.revive()
    if pole_in and pole_in.valid then
      transformer_parts.pole_in = pole_in
      pole_in.teleport(transformer_parts.position_in)
    end
  end

  local pole_out_ghost = surface.find_entities_filtered{area = bounding_box, ghost_name = "po-hidden-electric-pole-out", limit = 1}[1]
  if pole_out_ghost then
    local _, pole_out = pole_out_ghost.revive()
    if pole_out and pole_out.valid then
      transformer_parts.pole_out = pole_out
      pole_out.teleport(transformer_parts.position_out)
    end
  end
end

-- Returns false if a pole could not be created; it will be retried on the next check
---@param transformer_parts TransformerData
---@return boolean
function check_transformer_poles(transformer_parts)
  -- Called occasionally to fix breakages
  local pole_in = transformer_parts.pole_in
  if not (pole_in and pole_in.valid) then
    pole_in = transformer_parts.surface.create_entity{
      name = "po-hidden-electric-pole-in",
      position = transformer_parts.position_in,
      force = transformer_parts.force,
      raise_built = true
    }
    -- create_entity can return nil, and another mod's on-built handler can destroy the entity
    if not (pole_in and pole_in.valid) then return false end
    transformer_parts.pole_in = pole_in
  end
  local pole_in_connector = pole_in.get_wire_connector(copper, true)

  local pole_in_alt = transformer_parts.pole_in_alt
  if not (pole_in_alt and pole_in_alt.valid) then
    pole_in_alt = transformer_parts.transformer_surface.create_entity{
      name = "po-hidden-electric-pole-alt",
      position = transformer_parts.position_in,
      force = transformer_parts.force,
      raise_built = true
    }
    if not (pole_in_alt and pole_in_alt.valid) then return false end
    transformer_parts.pole_in_alt = pole_in_alt
  end
  pole_in_alt.get_wire_connector(copper, true).connect_to(pole_in_connector, false, defines.wire_origin.script)

  local pole_out = transformer_parts.pole_out
  if not (pole_out and pole_out.valid) then
    pole_out = transformer_parts.surface.create_entity{
      name = "po-hidden-electric-pole-out",
      position = transformer_parts.position_out,
      force = transformer_parts.force,
      raise_built = true
    }
    if not (pole_out and pole_out.valid) then return false end
    transformer_parts.pole_out = pole_out
  end
  local pole_out_connector = pole_out.get_wire_connector(copper, true)

  local pole_out_alt = transformer_parts.pole_out_alt
  if not (pole_out_alt and pole_out_alt.valid) then
    pole_out_alt = transformer_parts.transformer_surface.create_entity{
      name = "po-hidden-electric-pole-alt",
      position = transformer_parts.position_out,
      force = transformer_parts.force,
      raise_built = true
    }
    if not (pole_out_alt and pole_out_alt.valid) then return false end
    transformer_parts.pole_out_alt = pole_out_alt
  end
  pole_out_alt.get_wire_connector(copper, true).connect_to(pole_out_connector, false, defines.wire_origin.script)

  pole_in_connector.disconnect_from(pole_out_connector)
  return true
end

-- Returns false if an interface could not be created; it will be retried on the next check
---@param transformer_parts TransformerData
---@return boolean
function check_transformer_interfaces(transformer_parts)
  -- Called every tick
  local transformer_type = transformer_types[transformer_parts.transformer.name]
  if not transformer_type then return false end

  if not (transformer_parts.interface_in and transformer_parts.interface_in.valid) then
    local interface_in = transformer_parts.transformer_surface.create_entity{
      name = transformer_type.interface_in,
      position = transformer_parts.position_in,
      force = transformer_parts.force
    }
    if not interface_in then return false end
    transformer_parts.interface_in = interface_in
  end

  if not (transformer_parts.interface_out and transformer_parts.interface_out.valid) then
    local interface_out = transformer_parts.transformer_surface.create_entity{
      name = transformer_type.interface_out,
      position = transformer_parts.position_out,
      force = transformer_parts.force
    }
    if not interface_out then return false end
    transformer_parts.interface_out = interface_out
    -- Both halves must share a buffer size, which is only rewritten when it changes
    interface_out.electric_buffer_size = transformer_parts.interface_in.electric_buffer_size
  end
  return true
end

-- Brings existing transformers in line with the registered transformer types
-- after the mod configuration changed: transformers whose prototype is no longer
-- registered are taken apart, and interfaces of the wrong prototype (e.g. a mod
-- changed its registration) are replaced on the next tick.
function validate_transformer_types()
  for unit_number, transformer_parts in pairs(storage.transformers) do
    local entity = transformer_parts.transformer
    if entity and entity.valid then
      local transformer_type = transformer_types[entity.name]
      if not transformer_type then
        on_transformer_destroyed(unit_number)
      else
        local interface_in = transformer_parts.interface_in
        if interface_in and interface_in.valid and interface_in.name ~= transformer_type.interface_in then
          interface_in.destroy()
        end
        local interface_out = transformer_parts.interface_out
        if interface_out and interface_out.valid and interface_out.name ~= transformer_type.interface_out then
          interface_out.destroy()
        end
      end
    end
  end
end

---@param unit_number UnitNumber
function on_transformer_destroyed(unit_number)
  local transformer_parts = storage.transformers[unit_number]
  if transformer_parts then
    -- If the transformer itself is destroyed then the player won't get the item back
    for _, part_name in pairs({"pole_in", "pole_in_alt", "interface_in", "pole_out", "pole_out_alt", "interface_out"}) do
      local part = transformer_parts[part_name]
      if part and part.valid then
        part.destroy()
      end
    end
    storage.transformers[unit_number] = nil
  end
end

---@param tick GameTick
function update_transformers(tick)
  local efficiency = storage.global_settings["power-overload-transformer-efficiency"]
  local current_bucket = tick % 600

  for unit_number, transformer in pairs(storage.transformers) do
    local transformer_entity = transformer.transformer
    if transformer_entity and transformer_entity.valid then
      if transformer_entity.power_switch_state and check_transformer_interfaces(transformer) then
        if transformer.bucket == current_bucket then
          --log("Checking poles")
          check_transformer_poles(transformer)
        end
        local interface_in = transformer.interface_in
        local interface_out = transformer.interface_out
        local buffer_size = interface_in.electric_buffer_size
        local old_buffer_size = buffer_size
        local energy_in = interface_in.energy
        local energy_out = interface_out.energy
        -- Double buffer size if necessary
        -- Due to effiency calculations we don't always empty the buffer when we need more energy
        local effective_energy_out = (energy_out - buffer_size) / efficiency + buffer_size
        local saturated = energy_in == buffer_size and effective_energy_out <= 0
        if saturated then
          buffer_size = buffer_size * 1.01 + 1666.667
          -- Add a constant amount so that networks with low consumption and high variance can spin up in time
          -- 100kW = 100,000 / 60 = 1666.667
          if transformer.saturated_delivery then
            -- Saturated on consecutive ticks means demand jumped well above the buffer
            -- (e.g. a rocket silo moving its doors), so grow exponentially. This is based
            -- on what the output actually used up, which lags a tick behind the buffer
            -- size: doubling the buffer itself would overshoot and cause a large spike
            -- of consumption on the input network
            buffer_size = math.max(buffer_size, 2 * transformer.saturated_delivery)
          end
          --log("Increasing buffer size to support " .. math.floor(buffer_size * 60 / 1000000) .. "MW")
        elseif effective_energy_out / energy_in > 0.01 and buffer_size > 1000 then
          -- Shrink the buffer size if necessary
          buffer_size = buffer_size * 0.99
          --log("Decreasing buffer size to support " .. math.floor(buffer_size * 60 / 1000000) .. "MW")
        end

        -- Another mod can cap the throughput through the remote interface. Applied
        -- after growing so it also bounds the exponential growth on sustained demand
        local limit = transformer.limit
        if limit and buffer_size > limit / 60 then
          buffer_size = limit / 60
        end

        if buffer_size ~= old_buffer_size then
          interface_in.electric_buffer_size = buffer_size
          interface_out.electric_buffer_size = buffer_size
        end

        -- Transfer as much energy as possible. The output can hold more than the
        -- buffer when a limit has just been lowered: nothing is transferred then
        local output_space = math.max(0, buffer_size - energy_out)
        local ideal_input_used = output_space / efficiency
        local actual_input_used = math.min(ideal_input_used, energy_in)
        local actual_output_gained = actual_input_used * efficiency

        interface_in.energy = energy_in - actual_input_used
        interface_out.energy = energy_out + actual_output_gained
        transformer.saturated_delivery = saturated and energy_out + actual_output_gained or nil
        transformer.last_input = actual_input_used
      else
        transformer.last_input = nil
      end
    else
      on_transformer_destroyed(unit_number)
      mark_identity_dirty(true)
    end
  end
end
