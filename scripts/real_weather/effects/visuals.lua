-- Prevent duplicate initialization in the same Lua environment.
local initialized = rawget(_G, "__real_weather_effects_initialized")
if initialized then return initialized end

local weather_effects = {}

local sprite_z = 0
local sprite_scale = 2
local fast_sync_attempts = 60

-- Temporary workaround for the ONB client animation loop bug.
-- Disable once native looping is fixed.
local animation_loop_workaround = true

-- Animated weather effects.
local effects = {
  rain = {
    texture = "/server/assets/real_weather/rain/rain.png",
    animation = "/server/assets/real_weather/rain/rain.animation",

    states = {
      low = "LOW",
      medium = "MEDIUM",
      high = "HIGH"
    },

    loop_durations = {
      LOW = 1.389,
      MEDIUM = 0.330,
      HIGH = 0.330
    }
  },

  snow = {
    texture = "/server/assets/real_weather/snow/snow.png",
    animation = "/server/assets/real_weather/snow/snow.animation",

    states = {
      low = "LOW",
      medium = "MEDIUM",
      high = "HIGH"
    },

    loop_durations = {
      LOW = 3.2,
      MEDIUM = 3.2,
      HIGH = 1.6
    }
  },

  fog = {
    texture = "/server/assets/real_weather/fog/fog.png",
    animation = "/server/assets/real_weather/fog/fog.animation",

    states = {
      low = "LOW",
      medium = "MEDIUM",
      high = "HIGH"
    },

    loop_durations = {
      LOW = 4.4,
      MEDIUM = 4.4,
      HIGH = 4.4
    }
  },

  hail = {
    texture = "/server/assets/real_weather/hail/hail.png",
    animation = "/server/assets/real_weather/hail/hail.animation",

    states = {
      low = "LOW",
      medium = "MEDIUM",
      high = "HIGH"
    },

    loop_durations = {
      LOW = 1.6,
      MEDIUM = 1.6,
      HIGH = 1.6
    }
  },

  clouds = {
    texture = "/server/assets/real_weather/clouds/clouds.png",
    animation = "/server/assets/real_weather/clouds/clouds.animation",

    states = {
      low = "LOW",
      medium = "MEDIUM",
      high = "HIGH"
    },

    loop_durations = {
      LOW = 23.4,
      MEDIUM = 23.4,
      HIGH = 23.4
    }
  },

  thunderstorm = {
    texture = "/server/assets/real_weather/thunderstorm/thunderstorm.png",
    animation = "/server/assets/real_weather/thunderstorm/thunderstorm.animation",

    mandatory_secondary_effects = {
      "lightning"
    },

    states = {
      low = "LOW",
      medium = "MEDIUM",
      high = "HIGH"
    },

    loop_durations = {
      LOW = 0.4,
      MEDIUM = 0.4,
      HIGH = 0.4
    }
  },

  hailstorm = {
    texture = "/server/assets/real_weather/hailstorm/hailstorm.png",
    animation = "/server/assets/real_weather/hailstorm/hailstorm.animation",

    mandatory_secondary_effects = {
      "lightning"
    },

    states = {
      low = "LOW",
      medium = "MEDIUM",
      high = "HIGH"
    },

    loop_durations = {
      LOW = 0.4,
      MEDIUM = 0.4,
      HIGH = 0.4
    }
  },

  snow_grains = {
    texture = "/server/assets/real_weather/snow_grains/snow_grains.png",
    animation = "/server/assets/real_weather/snow_grains/snow_grains.animation",

    states = {
      low = "LOW",
      medium = "MEDIUM",
      high = "HIGH"
    },

    loop_durations = {
      LOW = 6.5,
      MEDIUM = 6.5,
      HIGH = 6.5
    }
  },
  -- Custom weather effects without a direct Open-Meteo mapping.
  sandstorm = {
    texture = "/server/assets/real_weather/sandstorm/sandstorm.png",
    animation = "/server/assets/real_weather/sandstorm/sandstorm.animation",

    states = {
      low = "LOW",
      medium = "MEDIUM",
      high = "HIGH"
    },

    loop_durations = {
      LOW = 1.1,
      MEDIUM = 1.1,
      HIGH = 1.1
    }
  },

  sunny = {
    texture = "/server/assets/real_weather/sunny/sunny.png",
    animation = "/server/assets/real_weather/sunny/sunny.animation",
    period = "day",

    states = {
      low = "LOW",
      medium = "MEDIUM",
      high = "HIGH"
    },

    loop_durations = {
      LOW = 0.95,
      MEDIUM = 0.95,
      HIGH = 0.95
    }
  },

}

for _, effect in pairs(effects) do
  effect.assets = {
    effect.texture,
    effect.animation
  }
end

-- Independent secondary weather effects.
-- Independent secondary weather effects.
local secondary_effects = {
  lightning = {
    type = "timed",
    sprite_id = "real_weather:light",
    texture = "/server/assets/real_weather/thunderstorm/light.png",
    animation = "/server/assets/real_weather/thunderstorm/thunderstorm.animation",
    state = "LIGHT",

    duration = 0.033,
    min_interval = 5,
    max_interval = 15
  },

  eclipse = {
    type = "persistent",
    sprite_id = "real_weather:eclipse",
    texture = "/server/assets/real_weather/eclipse/eclipse.png",
    animation = "/server/assets/real_weather/eclipse/eclipse.animation",
    state = "ECLIPSE",
    period = "day"
  },

  blood_moon = {
    type = "persistent",
    sprite_id = "real_weather:blood_moon",
    texture = "/server/assets/real_weather/blood_moon/blood_moon.png",
    alter_texture = "/server/assets/real_weather/blood_moon/blood_moon2.png",
    animation = "/server/assets/real_weather/blood_moon/blood_moon.animation",
    state = "BLOOD_MOON",
    period = "night"
  }
}

for _, effect in pairs(secondary_effects) do
  effect.assets = { effect.texture, effect.animation }
end

-- Return independent copies for the weather state layer.
function weather_effects.get_supported_secondary_effects()
  local names = {}
  for name in pairs(secondary_effects) do names[#names + 1] = name end
  table.sort(names)
  return names
end

function weather_effects.get_mandatory_secondary_effects(condition)
  local effect = effects[condition]
  local names = {}

  if effect and effect.mandatory_secondary_effects then
    for _, name in ipairs(effect.mandatory_secondary_effects) do
      names[#names + 1] = name
    end
  end

  return names
end

-- Visual runtime and recovery.
local area_weather, players, players_by_area = {}, {}, {}
local period_areas, period_cache, retry_areas = {}, {}, {}
local secondary_areas, secondary_players, secondary_by_area = {}, {}, {}
local cleanup_jobs, pending_players, missing_assets = {}, {}, {}
local log_times = {}
local retry_interval, sync_interval, audit_interval = 5, 1, 30

local function warn(key, message)
  local now = os.time()
  local last = log_times[key]
  if not last or now < last or now - last >= 30 then
    log_times[key] = now
    print("[Real Weather] " .. message)
  end
end

local function safe_call(fn, ...)
  if type(fn) ~= "function" then
    warn("missing_api", "Invalid API function")
    return false
  end

  local ok, result = pcall(fn, ...)
  if not ok or result == false then
    warn(fn, "API failure: " .. tostring(result))
    return false
  end

  return true
end

local function read_api(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, result = pcall(fn, ...)
  if not ok then
    warn(fn, "API read failed: " .. tostring(result))
    return nil
  end

  return result
end

local function draw_weather_sprite(player_id, sprite_id, state)
  return safe_call(Net.player_draw_sprite, player_id, sprite_id, {
    id = sprite_id .. ":0:0",
    x = 0,
    y = 0,
    z = sprite_z,
    sx = sprite_scale,
    sy = sprite_scale,
    anim_state = state
  })
end

local function asset_available(path)
  if read_api(Net.has_asset, path) ~= true then
    if not missing_assets[path] then
      missing_assets[path] = true
      warn(path, "Missing asset: " .. path)
    end
    return false
  end
  missing_assets[path] = nil
  return true
end

local function assets_available(effect)
  for _, path in ipairs(effect.assets) do
    if not asset_available(path) then return false end
  end
  return true
end

-- Diagnostic only: never prevents the module from starting.
function weather_effects.validate_assets()
  local missing, seen = {}, {}
  local function check(effect)
    for _, path in ipairs(effect.assets) do
      if not seen[path] then
        seen[path] = true
        if not asset_available(path) then
          missing[#missing + 1] = path
        end
      end
    end
  end

  for _, effect in pairs(effects) do check(effect) end

  for _, effect in pairs(secondary_effects) do
    check(effect)

    if effect.alter_texture then
      check({ assets = { effect.alter_texture } })
    end
  end
  table.sort(missing)
  return #missing == 0, missing
end

local function allocate_sprite(player_id, sprite_id, effect, state)
  if not assets_available(effect) then return false end
  for _, path in ipairs(effect.assets) do
    if not safe_call(Net.provide_asset_for_player, player_id, path) then
      return false
    end
  end
  return safe_call(Net.player_alloc_sprite, player_id, sprite_id,
    { texture_path = effect.texture, anim_path = effect.animation, anim_state = state })
end

-- Keep failed cleanup operations until they succeed or the player disconnects.
local function flush_cleanup(player_id)
  local jobs = cleanup_jobs[player_id]
  if not jobs then return true end

  for sprite_id, job in pairs(jobs) do
    if job.erase then
      job.erase = not safe_call(Net.player_erase_sprite,
        player_id, sprite_id .. ":0:0")
    end

    if not job.erase and safe_call(Net.player_dealloc_sprite,
          player_id, sprite_id) then
      jobs[sprite_id] = nil
    end
  end

  if next(jobs) then return false end
  cleanup_jobs[player_id] = nil
  return true
end

local function queue_cleanup(player_id, sprite_id, drawn, kind)
  local jobs = cleanup_jobs[player_id] or {}

  cleanup_jobs[player_id] = jobs

  if not jobs[sprite_id] then
    jobs[sprite_id] = { erase = drawn == true, kind = kind }
  end
end

-- Only block conflicting sprite operations.
local function has_cleanup_conflict(player_id, sprite_id, kind)
  local jobs = cleanup_jobs[player_id]

  if not jobs then return false end

  -- Never allocate a sprite that is pending cleanup.
  if sprite_id and jobs[sprite_id] then
    return true
  end

  -- Prevent overlapping primary weather effects.
  if kind == "primary" then
    for _, job in pairs(jobs) do
      if job.kind == "primary" and job.erase then
        return true
      end
    end
  end

  return false
end

-- =========================================================
-- TEMPORARY ANIMATION LOOP WORKAROUND
-- Remove once native animation looping is fixed in ONB.
-- =========================================================
local animation_loops = {}
local function register_animation_loop(player_id, sprite_id, effect, state)
  animation_loops[player_id] = nil
  if not animation_loop_workaround then return end

  local duration = effect.loop_durations and effect.loop_durations[state]
  if type(duration) == "number" and duration > 0 and duration < math.huge then
    animation_loops[player_id] = { sprite_id = sprite_id, state = state, duration = duration, elapsed = 0 }
  end
end

local function track_player(player_id, info)
  players[player_id] = info
  local ids = players_by_area[info.area_id] or {}
  players_by_area[info.area_id] = ids
  ids[player_id] = true
end

-- Release a single secondary sprite, preserving all other effects.
local function clear_secondary(player_id, name, send_cleanup)
  local group = secondary_players[player_id]
  if not group then return end
  local info = group.effects[name]
  if not info then return end

  group.effects[name] = nil
  if send_cleanup then
    queue_cleanup(player_id, info.sprite_id, info.drawn, "secondary")
  end

  if not next(group.effects) then
    secondary_players[player_id] = nil
    local members = secondary_by_area[group.area_id]
    if members then
      members[player_id] = nil
      if not next(members) then secondary_by_area[group.area_id] = nil end
    end
  end
end

local function clear_all_secondary(player_id, send_cleanup)
  local group = secondary_players[player_id]
  if not group then return end
  for name in pairs(group.effects) do
    clear_secondary(player_id, name, send_cleanup)
  end
end

-- Primary weather transitions must not remove independent secondary effects.
local function remove_primary(player_id, send_cleanup)
  animation_loops[player_id] = nil
  local info = players[player_id]
  if not info then return end
  players[player_id] = nil

  local ids = players_by_area[info.area_id]
  if ids then
    ids[player_id] = nil
    if not next(ids) then players_by_area[info.area_id] = nil end
  end

  if send_cleanup then
    queue_cleanup(player_id, info.sprite_id, info.drawn, "primary")
  end
end

local function remove_player(player_id, send_cleanup)
  clear_all_secondary(player_id, send_cleanup)
  remove_primary(player_id, send_cleanup)

  if not send_cleanup then
    cleanup_jobs[player_id] = nil
    return true
  end

  return flush_cleanup(player_id)
end

local function list_players(area_id)
  local ids = read_api(Net.list_players, area_id)
  if type(ids) == "table" then return ids end
  return nil
end

local function get_player_area(player_id)
  local area_id = read_api(Net.get_player_area, player_id)
  if type(area_id) == "string" and area_id ~= "" then
    return area_id
  end
  return nil
end

-- ============================================
-- VISUAL TIME PERIODS
-- ============================================

local visual_periods = {
  day = { start = 6 * 60 + 1, finish = 18 * 60 },
  night = { start = 18 * 60 + 1, finish = 6 * 60 }
}

local function get_current_minute()
  local time = os.date("*t")
  return time.hour * 60 + time.min
end

-- Read and normalize an area custom property.
local function read_time_property(area_id, property)
  local value = read_api(Net.get_area_custom_property, area_id, property)

  if type(value) ~= "string" then return nil end

  return value:lower():match("^%s*(.-)%s*$")
end

-- Optional Real Daytime compatibility.
local function get_area_daytime(area_id)
  local mode = read_time_property(area_id, "Ambient_day_night")

  -- Ignore Real Daytime when disabled or unconfigured.
  if mode ~= "sync" and mode ~= "cus" then
    return nil
  end

  local period = read_time_property(area_id, "Day_time")

  if period == "day" or period == "morning" or period == "afternoon" then
    return "day"
  end

  if period == "night" or period == "dawn" then
    return "night"
  end

  return nil
end

-- Alternative texture when Real Daytime visuals are disabled.
-- Select the texture according to Real Daytime visual activity.
local function get_secondary_texture(config, area_id)
  if not config.alter_texture then
    return config.texture
  end

  local mode = read_time_property(area_id, "Ambient_day_night")
  local phase = read_time_property(area_id, "Day_time")

  if (mode == "sync" or mode == "cus") and (phase == "day" or phase == "night" or phase == "dawn" or phase == "morning" or phase == "afternoon") then
    return config.texture
  end

  return config.alter_texture
end

local function is_period_active(period, area_id, minute)
  -- Effects without a period are always active.
  if period == nil then return true end

  local range = visual_periods[period]
  if not range then return false end

  -- Optional Real Daytime compatibility.
  if period == "day" or period == "night" then
    local daytime = get_area_daytime(area_id)

    if daytime then
      return daytime == period
    end
  end

  -- Fallback to the server's local time.
  minute = minute or get_current_minute()

  -- Normal time range.
  if range.start <= range.finish then
    return minute >= range.start and minute <= range.finish
  end

  -- Time range crossing midnight.
  return minute >= range.start or minute <= range.finish
end

-- Select a visual effect once per area update.
local function resolve_effect(weather, area_id)
  if type(weather) ~= "table" then return nil end
  local name = weather.condition
  local effect = effects[name]
  if not effect or not is_period_active(effect.period, area_id) then return nil end
  local state = effect.states[weather.intensity] or effect.states.low
  if not state then return nil end
  return name, effect, state
end

local function render_player(player_id, area_id, name, effect, state)
  local previous = players[player_id]

  if not effect then
    remove_primary(player_id, true)
    flush_cleanup(player_id)
    return not has_cleanup_conflict(player_id, nil, "primary")
  end

  local sprite_id = "real_weather:" .. name
  if previous and previous.area_id == area_id and previous.sprite_id == sprite_id then
    if previous.state == state then return true end
    if not draw_weather_sprite(player_id, sprite_id, state) then
      remove_primary(player_id, true)
      flush_cleanup(player_id)
      return false
    end
    previous.state = state
    register_animation_loop(player_id, sprite_id, effect, state)
    return true
  end

  remove_primary(player_id, true)
  flush_cleanup(player_id)
  if has_cleanup_conflict(player_id, sprite_id, "primary") then return false end
  if not allocate_sprite(player_id, sprite_id, effect, state) then return false end
  local info = { area_id = area_id, sprite_id = sprite_id, state = state, drawn = false }
  track_player(player_id, info)

  if not draw_weather_sprite(player_id, sprite_id, state) then
    remove_primary(player_id, true)
    flush_cleanup(player_id)
    return false
  end

  info.drawn = true
  register_animation_loop(player_id, sprite_id, effect, state)
  return true
end

-- Resolve mandatory and optional secondary effects.
local function selected_secondary(state)
  local selected = {}

  if not state then return selected end

  local function add(name)
    local config = type(name) == "string" and secondary_effects[name]

    if config then
      selected[name] = config
    else
      warn("invalid_secondary", "Unknown secondary effect: " .. tostring(name))
    end
  end

  -- Mandatory effects defined by the primary weather.
  local effect = effects[state.condition]

  if effect then
    for _, name in ipairs(effect.mandatory_secondary_effects or {}) do
      add(name)
    end
  end

  -- Additional effects selected by the weather state.
  for _, name in ipairs(state.secondary_effects or {}) do
    add(name)
  end

  return selected
end

-- Keep each effect's area timer when the selection is unchanged.
local function set_secondary(area_id, selected)
  local timers = secondary_areas[area_id] or {}
  for name in pairs(timers) do
    if not selected[name] then
      timers[name] = nil
      for player_id in pairs(secondary_by_area[area_id] or {}) do
        clear_secondary(player_id, name, true)
        flush_cleanup(player_id)
      end
    end
  end

  for name, config in pairs(selected) do
    if not timers[name] then
      timers[name] = {
        config = config,
        active = is_period_active(config.period, area_id),
        remaining = config.type == "timed"
            and math.random(config.min_interval, config.max_interval) or nil
      }
    end
  end
  secondary_areas[area_id] = next(timers) and timers or nil
end

local function resolve_secondary(area_id)
  local active = {}

  for name, timer in pairs(secondary_areas[area_id] or {}) do
    local config = timer.config

    if is_period_active(config.period, area_id) then
      local texture = get_secondary_texture(config, area_id)

      if texture ~= config.texture then
        -- Keep the shared effect configuration unchanged.
        local resolved = {}

        for key, value in pairs(config) do
          resolved[key] = value
        end

        resolved.texture = texture
        resolved.sprite_id = config.sprite_id .. ":alt"
        resolved.assets = { texture, config.animation }

        active[name] = resolved
      else
        active[name] = config
      end
    end
  end

  return active
end

-- One sprite per player and effect. Distinct secondary effects can coexist.
local function spawn_secondary(player_id, area_id, name, config)
  local group = secondary_players[player_id]
  if group and group.area_id ~= area_id then
    clear_all_secondary(player_id, true)
    flush_cleanup(player_id)
    group = nil
  end

  local info = group and group.effects[name]

  -- Reallocate only when the selected texture changes.
  if info and info.texture ~= config.texture then
    clear_secondary(player_id, name, true)
    flush_cleanup(player_id)

    group = secondary_players[player_id]
    info = nil
  end

  -- Prevent overlapping textures while either variant is pending cleanup.
  if config.alter_texture then
    local base_id = secondary_effects[name].sprite_id

    if has_cleanup_conflict(player_id, base_id, "secondary") or has_cleanup_conflict(player_id, base_id .. ":alt", "secondary") then
      return false
    end
  end

  if info and info.drawn then return true end
  if has_cleanup_conflict(player_id, config.sprite_id, "secondary") then return false end
  if not info then
    if not allocate_sprite(player_id, config.sprite_id, config, config.state) then
      return false
    end
    group = group or { area_id = area_id, effects = {} }
    secondary_players[player_id] = group
    local members = secondary_by_area[area_id] or {}
    secondary_by_area[area_id] = members
    members[player_id] = true
    info = { sprite_id = config.sprite_id, texture = config.texture, drawn = false }
    group.effects[name] = info
  end

  if not draw_weather_sprite(player_id, info.sprite_id, config.state) then
    clear_secondary(player_id, name, true)
    flush_cleanup(player_id)
    return false
  end

  info.drawn = true
  if config.type == "timed" then info.remaining = config.duration end
  return true
end

-- Persistent effects are drawn on synchronization; timed effects are drawn
-- only when their shared area timer fires.
local function sync_secondary(player_id, area_id, active)
  local group = secondary_players[player_id]
  if group then
    if group.area_id ~= area_id then
      clear_all_secondary(player_id, true)
    else
      for name in pairs(group.effects) do
        if not active[name] then clear_secondary(player_id, name, true) end
      end
    end
    flush_cleanup(player_id)
  end

  local success = true
  for name, config in pairs(active) do
    if config.type == "persistent" then
      if not spawn_secondary(player_id, area_id, name, config) then success = false end
    end
  end

  -- Report secondary effects that are still pending removal.
  for _, job in pairs(cleanup_jobs[player_id] or {}) do
    if job.kind == "secondary" and job.erase then
      success = false
    end
  end

  return success
end

local function request_sync(player_id)
  pending_players[player_id] = { due = os.time(), attempts = 0 }
end

-- Recover players whose area transfer was not detected.
local function sync_if_transferred(player_id, old_area)
  local current_area = get_player_area(player_id)

  if current_area and current_area ~= old_area and not pending_players[player_id] then
    request_sync(player_id)
  end
end

local function refresh_area_population(area_id)
  local ids = list_players(area_id)

  if not ids then
    local _, effect = resolve_effect(area_weather[area_id], area_id)

    -- Remove known primary sprites when no primary effect is desired.
    if not effect then
      for player_id in pairs(players_by_area[area_id] or {}) do
        remove_primary(player_id, true)
        flush_cleanup(player_id)
        sync_if_transferred(player_id, area_id)
      end
    end

    local active = resolve_secondary(area_id)

    -- Remove inactive secondary effects from known players.
    for player_id in pairs(secondary_by_area[area_id] or {}) do
      local group = secondary_players[player_id]

      if group then
        for name, info in pairs(group.effects) do
          local config = active[name]

          if not config or info.texture ~= config.texture then
            clear_secondary(player_id, name, true)
          end
        end

        flush_cleanup(player_id)
      end
    end

    retry_areas[area_id] = os.time() + retry_interval
    return false
  end

  local name, effect, state = resolve_effect(area_weather[area_id], area_id)

  local active = resolve_secondary(area_id)
  local present, success = {}, true

  for _, player_id in ipairs(ids) do
    present[player_id] = true

    if not render_player(player_id, area_id, name, effect, state) then
      success = false
    end

    if not sync_secondary(player_id, area_id, active) then
      success = false
    end
  end

  -- Remove primary effects from players who left the area.
  for player_id in pairs(players_by_area[area_id] or {}) do
    if not present[player_id] then
      remove_primary(player_id, true)
      flush_cleanup(player_id)
      sync_if_transferred(player_id, area_id)
    end
  end

  -- Remove secondary effects from players who left the area.
  for player_id in pairs(secondary_by_area[area_id] or {}) do
    if not present[player_id] then
      clear_all_secondary(player_id, true)
      flush_cleanup(player_id)
      sync_if_transferred(player_id, area_id)
    end
  end

  -- Update the secondary period and texture snapshot.
  for secondary_name, timer in pairs(secondary_areas[area_id] or {}) do
    local config = active[secondary_name]

    timer.active = config ~= nil
    timer.texture = config and config.texture or nil
  end

  if success then
    retry_areas[area_id] = nil

    if period_areas[area_id] then
      period_cache[area_id] = effect ~= nil
    else
      period_cache[area_id] = nil
    end
  else
    retry_areas[area_id] = os.time() + retry_interval
  end

  return success
end

function weather_effects.set_weather(area_id, state)
  if type(area_id) ~= "string" or area_id == "" then return false end
  if state ~= nil and (type(state) ~= "table" or type(state.condition) ~= "string" or (state.secondary_effects ~= nil and type(state.secondary_effects) ~= "table")) then
    warn("invalid_state", "Invalid weather state")
    return false
  end

  local selected = selected_secondary(state)
  area_weather[area_id] = state and
      { condition = state.condition, intensity = type(state.intensity) == "string" and state.intensity or "low" } or nil

  local effect = state and effects[state.condition]

  period_areas[area_id] = effect and effect.period or nil
  period_cache[area_id] = nil

  set_secondary(area_id, selected)
  return refresh_area_population(area_id)
end

function weather_effects.refresh_area(area_id)
  if type(area_id) ~= "string" or area_id == "" then return false end
  return refresh_area_population(area_id)
end

local function sync_player(player_id)
  local area_id = get_player_area(player_id)
  if not area_id then return false end
  local name, effect, state = resolve_effect(area_weather[area_id], area_id)
  local primary_ok = render_player(player_id, area_id, name, effect, state)
  local secondary_ok = sync_secondary(player_id, area_id, resolve_secondary(area_id))
  return primary_ok and secondary_ok, area_id
end

Net:on("player_join", function(event)
  request_sync(event.player_id)
end)

Net:on("player_area_transfer", function(event)
  remove_player(event.player_id, true)
  request_sync(event.player_id)
end)

Net:on("player_disconnect", function(event)
  pending_players[event.player_id] = nil
  remove_player(event.player_id, false)
end)

local function audit_areas()
  local ids = read_api(Net.list_areas)
  if type(ids) ~= "table" then return end

  local live = {}
  local count = 0

  for index, id in pairs(ids) do
    if type(index) ~= "number" or index < 1 or index > #ids or index ~= math.floor(index) or type(id) ~= "string" or id == "" then
      return
    end

    live[id] = true
    count = count + 1
  end

  if count ~= #ids then return end

  local function prune(map)
    for id in pairs(map) do
      if not live[id] then map[id] = nil end
    end
  end

  for area_id, members in pairs(players_by_area) do
    if not live[area_id] then
      for player_id in pairs(members) do
        remove_player(player_id, true)
        request_sync(player_id)
      end
    end
  end

  for area_id, members in pairs(secondary_by_area) do
    if not live[area_id] then
      for player_id in pairs(members) do
        clear_all_secondary(player_id, true)
        flush_cleanup(player_id)
        request_sync(player_id)
      end
    end
  end
  prune(area_weather); prune(period_areas); prune(period_cache)
  prune(retry_areas); prune(secondary_areas)

  -- Reconcile the population of managed areas even when weather is unchanged.
  for area_id in pairs(area_weather) do
    if not retry_areas[area_id] then
      refresh_area_population(area_id)
    end
  end
end

local last_check, next_audit = nil, 0

Net:on("tick", function()
  local now = os.time()
  if now == last_check then return end

  if last_check and now < last_check then
    next_audit = now
    for _, job in pairs(pending_players) do job.due = now end
    for id in pairs(retry_areas) do retry_areas[id] = now end
  end

  if not last_check and type(Net.has_asset) == "function" then
    weather_effects.validate_assets()
  end

  last_check = now

  if now >= next_audit then
    next_audit = now + audit_interval
    audit_areas()
  end

  for player_id in pairs(cleanup_jobs) do flush_cleanup(player_id) end

  -- Synchronize players with a slower retry interval
  -- after repeated failures.
  for player_id, job in pairs(pending_players) do
    if now >= job.due then
      if sync_player(player_id) then
        pending_players[player_id] = nil
      else
        job.attempts = math.min(job.attempts + 1, fast_sync_attempts)

        if job.attempts >= fast_sync_attempts then
          job.due = now + retry_interval
          warn("sync_delayed", "Player synchronization delayed: " .. tostring(player_id))
        else
          job.due = now + sync_interval
        end
      end
    end
  end

  for area_id, due in pairs(retry_areas) do
    if now >= due then refresh_area_population(area_id) end
  end

  local minute = get_current_minute()
  for area_id, period in pairs(period_areas) do
    if not retry_areas[area_id] and period_cache[area_id] ~= is_period_active(period, area_id, minute) then
      refresh_area_population(area_id)
    end
  end

  -- Detect changes in secondary periods and alternative textures.
  for area_id, timers in pairs(secondary_areas) do
    if not retry_areas[area_id] then
      for _, timer in pairs(timers) do
        local config = timer.config

        if config.period or config.alter_texture then
          local active = is_period_active(config.period, area_id, minute)
          local texture = active and get_secondary_texture(config, area_id) or nil

          if timer.active ~= active or timer.texture ~= texture then
            refresh_area_population(area_id)
            break
          end
        end
      end
    end
  end
end)

local function tick_delta(event)
  local dt = type(event) == "table" and tonumber(event.delta_time) or 0
  if dt > 0 and dt < math.huge then return dt end
  return 0
end

-- Temporary workaround tick. Keep separate from secondary effects.
if animation_loop_workaround then
  Net:on("tick", function(event)
    local dt = tick_delta(event)
    if dt == 0 then return end

    for player_id, data in pairs(animation_loops) do
      data.elapsed = data.elapsed + dt
      if data.elapsed >= data.duration then
        data.elapsed = data.elapsed % data.duration
        if not draw_weather_sprite(player_id, data.sprite_id, data.state) then
          remove_player(player_id, true)
          request_sync(player_id)
        end
      end
    end
  end)
end

-- Independent timers per area and secondary effect.
Net:on("tick", function(event)
  local dt = tick_delta(event)
  if dt == 0 then return end

  for player_id, group in pairs(secondary_players) do
    for name, info in pairs(group.effects) do
      if info.remaining then
        info.remaining = info.remaining - dt
        if info.remaining <= 0 then
          info.remaining = nil
          if safe_call(Net.player_erase_sprite, player_id, info.sprite_id .. ":0:0") then
            info.drawn = false
          else
            clear_secondary(player_id, name, true)
            flush_cleanup(player_id)
          end
        end
      end
    end
  end

  for area_id, timers in pairs(secondary_areas) do
    local ids

    for name, timer in pairs(timers) do
      local config = timer.config

      if config.type == "timed" and timer.active then
        timer.remaining = timer.remaining - dt

        if timer.remaining <= 0 then
          timer.remaining = math.random(config.min_interval, config.max_interval)

          -- Recheck the period before spawning.
          if is_period_active(config.period, area_id) then
            if ids == nil then
              ids = {}

              for _, player_id in ipairs(list_players(area_id) or {}) do
                if get_player_area(player_id) == area_id then
                  ids[#ids + 1] = player_id
                end
              end
            end

            for _, player_id in ipairs(ids) do
              spawn_secondary(player_id, area_id, name, config)
            end
          end
        end
      end
    end
  end
end)

rawset(_G, "__real_weather_effects_initialized", weather_effects)
return weather_effects
