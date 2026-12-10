local always_disconnect = {
  ["po-hidden-electric-pole-in"] = true,
  ["po-hidden-electric-pole-out"] = true,
}

local never_disconnect = {
  ["factory-power-pole"] = true,
  ["factory-power-connection"] = true,
  ["factory-overflow-pole"] = true,
  ["factory-circuit-connector"] = true,
}

-- How long a sampled network consumption stays usable. Re-reading it every tick
-- would cost one API call per consuming prototype in the network, while poles are
-- only checked now and then anyway.
local CONSUMPTION_TTL = 20
local CONSUMPTION_PURGE_INTERVAL = 600

-- Transformers refill their buffer in short bursts when demand jumps behind them,
-- so their draw is averaged instead of read from the latest sample
-- (the input interfaces of every registered transformer)
local AVERAGED_CONSUMERS = transformer_interface_in_names

---@param statistics LuaFlowStatistics
---@param name string
---@param quality string
---@param average boolean  -- the average over five seconds instead of the latest tick
---@return double
local function get_consumption_of(statistics, name, quality, average)
  return 60 * statistics.get_flow_count{
    name = {name = name, quality = quality},
    category = "input",
    precision_index = defines.flow_precision_index.five_seconds,
    -- Without a sample index the result is the average over the whole five seconds
    sample_index = not (average or AVERAGED_CONSUMERS[name]) and 1 or nil,
    count = false,
  }
end

---@param pole LuaEntity
---@param max_consumption double
---@return PoleData
function make_pole_data(pole, max_consumption)
  ---@type PoleData
  local pole_data = {
    entity = pole,
    unit_number = pole.unit_number,  ---@diagnostic disable-line: assign-type-mismatch
    max_consumption = max_consumption
  }
  storage.pole_index[pole_data.unit_number] = pole_data
  return pole_data
end

---@param pole LuaEntity
---@param tags Tags?
---@param player LuaPlayer?
function on_pole_built(pole, tags, player)
  local pole_name = pole.name
  local pole_connector = pole.get_wire_connector(copper, true) ---@cast pole_connector -nil
  for _, connection in pairs(pole_connector.real_connections) do
    local neighbour_connector = connection.target
    local neighbour = neighbour_connector.owner
    local neighbour_type = neighbour.type
    local neighbour_name = neighbour.name
    if neighbour_type == "entity-ghost" then
      neighbour_type = neighbour.ghost_type
      neighbour_name = neighbour.ghost_name
    end
    local disconnect_all = player and not player.is_shortcut_toggled("po-auto-connect-poles")

    -- 'compatibility' defined by being on the same max_consumption scale (supports variants without checking name)
    -- AND at least neighbour quality to support quality upgrades and safely isolate downgrades.
    -- Poles without a max_consumption (e.g. from mods that are not registered) are only compatible with the same prototype.
    local is_compatible = function () -- function for lazy execution (i.e. after never and always checks).
      local own = storage.max_consumptions[pole_name]
      local other = storage.max_consumptions[neighbour_name]
      if not (own and other) then
        return pole_name == neighbour_name
      end
      return own[pole.quality.name] == other[pole.quality.name]
        and pole.quality.level >= neighbour.quality.level
    end

    -- Poles built from a blueprint keep the wires the player asked for, but the
    -- engine also auto-connects them to nearby poles that were not in the
    -- blueprint, so incompatible connections must still be removed.
    local skip_disconnect_all = tags and tags["po-skip-disconnection"]
    if neighbour_type == "electric-pole"
        and not (never_disconnect[pole_name] or never_disconnect[neighbour_name])
        and (
          (disconnect_all and not skip_disconnect_all)
          or always_disconnect[pole_name] or always_disconnect[neighbour_name]
          or (not is_compatible() and storage.global_settings["power-overload-disconnect-different-poles"])
        )
        then
          pole_connector.disconnect_from(neighbour_connector)
    end
  end
  if storage.max_consumptions[pole.name] then
    local pole_data = make_pole_data(pole, storage.max_consumptions[pole.name][pole.quality.name])
    if is_fuse(pole) then
      table.insert(storage.fuses, pole_data)
    else
      table.insert(storage.poles, pole_data)
    end
  end
end

---@param statistics LuaFlowStatistics
---@param average boolean  -- the average over five seconds instead of the latest tick
---@return double
function get_total_consumption(statistics, average)
  local total = 0

  -- input_quality_counts lists only the (quality, prototype) pairs that actually
  -- exist, so it avoids asking for every prototype at every quality. Its outer
  -- key is documented as the quality name, but the orientation is detected
  -- rather than assumed: getting it wrong would silently report zero
  -- consumption and stop poles from ever overloading.
  local quality_counts = statistics.input_quality_counts
  if quality_counts then
    for outer, inner in pairs(quality_counts) do
      if type(inner) == "table" then
        if quality_names[outer] then
          for name, _ in pairs(inner) do
            total = total + get_consumption_of(statistics, name, outer, average)
          end
        else
          for quality_name, _ in pairs(inner) do
            if quality_names[quality_name] then
              total = total + get_consumption_of(statistics, outer, quality_name, average)
            end
          end
        end
      end
    end
    return total
  end

  for name, _ in pairs(statistics.input_counts) do
    for quality_name, _ in pairs(quality_names) do
      total = total + get_consumption_of(statistics, name, quality_name, average)
    end
  end
  return total
end

-- Consumption of the pole's network: the lower of its draw on the latest tick
-- and its five-second average.
-- * When a network that was without power is reconnected (e.g. after a pole
--   exploded), every machine refills its internal buffer on the same few ticks.
--   That surge shows on the latest tick but barely moves the average, so it no
--   longer destroys the pole that was just rebuilt.
-- * Right after a network splits, its average can still include what the other
--   part used to draw, but its latest tick only shows what it draws now.
-- A real, sustained overload raises both, so poles still fail, just once the
-- average has caught up (within five seconds).
--
-- The average is only read when the latest tick is above `limit`: below it the
-- lower of the two cannot be above it either, and skipping it keeps the cost of
-- sampling a network the same as reading the latest tick alone. Without a limit
-- (e.g. for display) both are read.
--
-- Samples are cached per network for CONSUMPTION_TTL ticks. The cache lives in
-- storage rather than in a module local: this value decides whether a pole
-- dies, so a cache that did not survive save/load identically on every peer
-- would desync a multiplayer game.
---@param pole LuaEntity
---@param tick GameTick
---@param limit double?
---@return double
function get_network_consumption(pole, tick, limit)
  local network_id = pole.electric_network_id
  if not network_id then return 0 end
  local cache = storage.consumption_cache
  local entry = cache[network_id]
  if not (entry and entry.latest and tick - entry.tick < CONSUMPTION_TTL) then
    entry = {tick = tick, latest = get_total_consumption(pole.electric_network_statistics, false)}
    cache[network_id] = entry
  end
  local latest = entry.latest
  if limit and latest <= limit then return latest end
  local average = entry.average
  if not average then
    average = get_total_consumption(pole.electric_network_statistics, true)
    entry.average = average
  end
  return math.min(latest, average)
end

-- Drops entries for networks that stopped being sampled (merged, split, or the
-- last pole of the network was removed).
---@param tick GameTick
function purge_consumption_cache(tick)
  if tick % CONSUMPTION_PURGE_INTERVAL ~= 0 then return end
  local cache = storage.consumption_cache
  for network_id, entry in pairs(cache) do
    if tick - entry.tick > CONSUMPTION_PURGE_INTERVAL then
      cache[network_id] = nil
    end
  end
end

---@param pole LuaEntity
---@param consumption double
---@param log_to_chat boolean
local function alert_on_destroyed(pole, consumption, log_to_chat)
  local force = pole.force
  if force then
    for _, player in pairs(force.players) do
      player.add_alert(pole, defines.alert_type.entity_destroyed)
    end
    if log_to_chat then
      force.print({"overload-alert.alert", pole.name, math.ceil(consumption / 1000000)})  -- In MW
    end
  end
end

-- Lets other mods react to an overload (see the remote interface). Raised just
-- before the pole is destroyed, damaged or set on fire, so the entity is still valid.
---@param pole LuaEntity
---@param consumption double
---@param max_consumption double
---@param action "destroy"|"damage"|"fire"
local function raise_pole_overloaded(pole, consumption, max_consumption, action)
  script.raise_event(on_pole_overloaded_event, {
    entity = pole,
    consumption = consumption,
    -- Stored with 1% leeway; report the configured value
    max_consumption = max_consumption / 1.01,
    action = action,
  })
end

---@param pole_type PoleType
---@param tick GameTick
function update_poles(pole_type, tick)
  local poles
  if pole_type == "pole" then
    poles = storage.poles
  elseif pole_type == "fuse" then
    poles = storage.fuses
  end
  local table_size = #poles
  if table_size == 0 then return end

  local global_settings = storage.global_settings
  local log_to_chat = global_settings["power-overload-log-to-chat"]
  local destroy_pole_setting = global_settings["power-overload-on-pole-overload"]

  local average_tick_delay
  if destroy_pole_setting == "nothing" then
    return
  elseif destroy_pole_setting == "fire" then
    average_tick_delay = 600
  elseif destroy_pole_setting == "destroy" then
    -- Check each pole on average every 5 seconds (60 * 5 = 300)
    average_tick_delay = 300
  else
    -- Check each pole on average every 1 second
    average_tick_delay = 60
  end

  if pole_type == "fuse" then
    -- Check fuses 10x as often
    average_tick_delay = average_tick_delay / 10
  end

  -- + 1 ensures that we always check at least one pole 1
  local poles_to_check = math.floor(table_size / average_tick_delay) + 1
  for _ = 1, poles_to_check do
    local i = math.random(table_size)
    local pole_data = poles[i]
    local pole = pole_data.entity
    if pole and pole.valid then
      local max_consumption = pole_data.max_consumption
      local consumption = get_network_consumption(pole, tick, max_consumption)
      if max_consumption and consumption > max_consumption then
        if destroy_pole_setting == "destroy" then
          --log("Pole being killed at consumption " .. math.ceil(consumption / 1000000) .. "MW which is above max_consumption " .. math.ceil(max_consumption / 1000000) .. "MW")
          raise_pole_overloaded(pole, consumption, max_consumption, "destroy")
          -- A handler may already have removed the pole
          if pole.valid then
            alert_on_destroyed(pole, consumption, log_to_chat)
            pole.die()
          end
          poles[i] = poles[table_size]
          poles[table_size] = nil
          table_size = table_size - 1
        elseif destroy_pole_setting == "fire" and pole_type ~= "fuse" then
          local consumption_ratio = consumption / max_consumption
          if consumption_ratio > 1 then
            if (consumption_ratio + 0.01) * math.random() > 1 then
              --log("Pole has caught fire")
              raise_pole_overloaded(pole, consumption, max_consumption, "fire")
              if pole.valid then
                pole.surface.create_entity{
                  name = "fire-flame",
                  position = pole.position,
                }
              end
            end
          end
        else
          local damage_amount = (consumption / max_consumption - 0.95) * 10
          --log("Pole being damaged " .. damage_amount)
          raise_pole_overloaded(pole, consumption, max_consumption, "damage")
          if pole.valid then
            if damage_amount > pole.health then
              alert_on_destroyed(pole, consumption, log_to_chat)
            end
            pole.damage(damage_amount, 'neutral')
          end
        end
      end
    else
      local unit_number = pole_data.unit_number
      if unit_number then
        storage.pole_index[unit_number] = nil
        clear_pole_overlay(unit_number)
      end
      poles[i] = poles[table_size]
      poles[table_size] = nil
      table_size = table_size - 1
    end
    if table_size == 0 then return end
  end
end
