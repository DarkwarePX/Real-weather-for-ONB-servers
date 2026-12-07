--[[
* ---------------------------------------------------------- *
             real_weather v0.1 by Darkware

  optional dependency (SYNC only): json.lua by rxi license: MIT
  source: https://github.com/rxi/json.lua
* ---------------------------------------------------------- *
]]

-- Share the same instance if the loader uses different require/dofile paths.
local initialized = rawget(_G, "__real_weather_initialized")
if initialized then return initialized end

local json_loaded, json = pcall(require, "scripts/libs/json")

if not json_loaded or type(json) ~= "table" or type(json.decode) ~= "function" then
  json = nil
end

-- Optional logger integration.
local weather_logger = nil

do
  local loaded, shared = pcall(require, "scripts/logger/logger")

  if loaded and type(shared) == "table"
      and type(shared.register) == "function" then
    local registered, instance = pcall(shared.register, "real_weather")

    if registered and type(instance) == "table"
        and type(instance.error) == "function" then
      weather_logger = instance
    end
  end
end

local RealWeather = {}

local weather_effects = require("scripts/real_weather/effects/visuals")
RealWeather.effects = weather_effects

local VALID_SECONDARY_EFFECTS = {}

for _, name in ipairs(weather_effects.get_supported_secondary_effects()) do
  VALID_SECONDARY_EFFECTS[name] = true
end

-- Optional cleanup for unused weather cache.
RealWeather.cache_cleanup = {
  enabled = true,     -- Enable or disable automatic cleanup.
  unused_after = 1800 -- Remove unused coordinates after 30 minutes.
}

-- ============================================
-- SETTINGS
-- ============================================

local API_URL = "https://api.open-meteo.com/v1/forecast"
local FETCH_INTERVAL = 600    -- 10 minutes between successful fetches.
local RETRY_INTERVAL = 120    -- 2 minutes after a failed request.
local REQUEST_TIMEOUT = 90    -- Ignore responses from stalled requests.
local FORCE_COOLDOWN = 30     -- Even forced refreshes are rate-limited.
local AREA_SCAN_INTERVAL = 30 -- Notice map property changes periodically.


-- Load AUTO configurations
local auto_settings = require("scripts/real_weather/auto_config")

RealWeather.auto_config = auto_settings.presets

-- Global special dates (AUTO only)
RealWeather.auto_fixed_dates = auto_settings.fixed_dates or {}

local VALID_MODES = { sync = true, off = true, auto = true, cus = true }

local SUPPORTED_CONDITIONS = {
  "clear",
  "clouds",
  "fog",
  "rain",
  "snow",
  "snow_grains",
  "thunderstorm", --it necessarily has the secondary lightning effect
  "hailstorm",    --it necessarily has the secondary lightning effect
  --Open-Meteo is not compatible with the weather types listed below, so do not expect to see them in sync mode.
  "hail",
  "sandstorm",
  "sunny",
}

local VALID_CONDITIONS = {}

for _, condition in ipairs(SUPPORTED_CONDITIONS) do
  VALID_CONDITIONS[condition] = true
end

local VALID_INTENSITIES = { low = true, medium = true, high = true }

-- These conditions have no varying intensity at present.
local FIXED_LOW = {
  clear = true,
  clouds = true,
  fog = true,
  snow_grains = true,
  hail = true,
  thunderstorm = true,
  hailstorm = true,
  sandstorm = true,
  sunny = true,
}

-- Explicit WMO codes. Intensity is derived from documented WMO levels,
-- not from arbitrary precipitation thresholds.
-- Thunderstorm codes 96 and 99 include hail as an additional characteristic.
local WMO = {
  [0]  = { "clear", "low" },
  [1]  = { "clear", "low" },
  [2]  = { "clouds", "low" },
  [3]  = { "clouds", "low" },
  [45] = { "fog", "low" },
  [48] = { "fog", "low" },
  [51] = { "rain", "low" },
  [53] = { "rain", "medium" },
  [55] = { "rain", "high" },
  [56] = { "rain", "low" },
  [57] = { "rain", "high" },
  [61] = { "rain", "low" },
  [63] = { "rain", "medium" },
  [65] = { "rain", "high" },
  [66] = { "rain", "low" },
  [67] = { "rain", "high" },
  [71] = { "snow", "low" },
  [73] = { "snow", "medium" },
  [75] = { "snow", "high" },
  [77] = { "snow_grains", "low" },
  [80] = { "rain", "low" },
  [81] = { "rain", "medium" },
  [82] = { "rain", "high" },
  [85] = { "snow", "low" },
  [86] = { "snow", "high" },
  [95] = { "thunderstorm", "low" },
  [96] = { "hailstorm", "low" },
  [97] = { "thunderstorm", "low" },
  [99] = { "hailstorm", "low" }
}

local PROPERTY_NAMES = {
  weather_mode = "Weather_mode",
  weather_latitude = "Weather_latitude",
  weather_longitude = "Weather_longitude",
  weather_condition = "Weather_condition",
  weather_intensity = "Weather_intensity",
  weather_secondary_effects = "Weather_secondary_effects",
  weather_autopreset = "Weather_autopreset"
}

local area_states = {}
local location_cache = {}
local area_errors = {}
local change_listeners = {}
local next_listener_id = 0

local next_scan = 0
local last_tick_time = nil
local next_auto_check = 0

local auto_areas = {}
local auto_queues = {}

local auto_preset_overrides = {}
local saved_area_presets = {}
local known_area_presets = {}
local area_property_write_status = {}

local AUTO_SAVE_PATH = "scripts/real_weather/data/auto_forecast.dat"
local AUTO_TEMP_PATH = AUTO_SAVE_PATH .. ".tmp"
local AUTO_BACKUP_PATH = AUTO_SAVE_PATH .. ".bak"
local AUTO_OLD_BACKUP_PATH = AUTO_SAVE_PATH .. ".bak.old"
local AUTO_SECOND_TEMP_PATH = AUTO_SAVE_PATH .. ".tmp.new"

local AUTO_SAVE_RETRY = 30
local MAX_FORECAST = 256
local MAX_REVISION = 9007199254740990

local auto_save_pending = false
local auto_revision = 0
local next_auto_save_retry = 0


local function log(message, level)
  local text = "[Real Weather] " .. tostring(message)
  level = level or "error"

  if weather_logger then
    local method = weather_logger[level]

    if type(method) == "function" then
      local ok = pcall(method, weather_logger, text)

      if ok then
        return
      end
    end
  end

  -- Fallback when the optional logger is unavailable.
  print(text)
end

-- Optional dependencies status.
local function log_dependency(name, loaded, detail)
  local status = loaded and "LOADED" or "NOT LOADED"
  local message = "Dependency " .. name .. ": " .. status

  if detail and not loaded then
    message = message .. " - " .. detail
  end

  log(message, loaded and "info" or "warn")
end

log("Checking optional dependencies...", "info")

log_dependency("JSON (SYNC)", json ~= nil, "SYNC unavailable")
log_dependency("Logger", weather_logger ~= nil, "using print()")

local function normalize_text(value)
  if type(value) ~= "string" then return nil end
  return value:match("^%s*(.-)%s*$"):lower()
end

-- Copy valid secondary effect names, ignoring invalid entries.
local function copy_secondary_names(names)
  local result, seen = {}, {}

  if type(names) ~= "table" then return result end

  for index, name in pairs(names) do
    if type(index) == "number"
        and index >= 1
        and index == math.floor(index)
        and type(name) == "string"
        and VALID_SECONDARY_EFFECTS[name]
        and not seen[name] then
      seen[name] = true
      result[#result + 1] = name
    end
  end

  table.sort(result)

  return result
end

-- Combine selected and mandatory secondary effects.
local function effective_secondary_effects(condition, selected)
  local result, seen = {}, {}

  local function add(names)
    for _, name in ipairs(names or {}) do
      if not seen[name] then
        seen[name] = true
        result[#result + 1] = name
      end
    end
  end

  add(weather_effects.get_mandatory_secondary_effects(condition))
  add(selected)

  table.sort(result)

  return result
end

-- ============================================
-- AUTO SPECIAL DATES
-- ============================================

local function get_fixed_auto_weather(date)
  local dates = RealWeather.auto_fixed_dates

  if type(dates) ~= "table" then
    return nil
  end

  -- Specific dates have priority.
  local key = date
  local fixed = dates[key]

  -- Fallback to annual dates.
  if not fixed then
    key = date:sub(6, 10)
    fixed = dates[key]
  end

  if type(fixed) ~= "table" then
    return nil
  end

  local condition = normalize_text(fixed.condition)
  local intensity = normalize_text(fixed.intensity or "low")

  -- Validate weather using existing rules.
  if not VALID_CONDITIONS[condition] then
    return nil
  end

  if not VALID_INTENSITIES[intensity] then
    return nil
  end

  if FIXED_LOW[condition] then
    intensity = "low"
  end

  -- Ignore invalid secondary effects without cancelling the special date.
  local selected = {}

  if type(fixed.secondary_effects) == "table" then
    for _, name in ipairs(fixed.secondary_effects) do
      if type(name) == "string" and VALID_SECONDARY_EFFECTS[name] then
        selected[#selected + 1] = name
      end
    end
  end

  return {
    condition = condition,
    intensity = intensity,
    fixed_date = key,
    secondary_effects = effective_secondary_effects(condition, selected)
  }
end


local function report_issue(area_id, reason)
  if area_errors[area_id] ~= reason then
    area_errors[area_id] = reason
    log("Area '" .. tostring(area_id) .. "': " .. tostring(reason))
  end
end

local function clear_issue(area_id)
  area_errors[area_id] = nil
end

local area_list_failed = false

local function list_weather_areas()
  local ok, areas = pcall(Net.list_areas)
  local valid = ok and type(areas) == "table"

  if valid then
    local count = 0

    for index, area_id in pairs(areas) do
      if type(index) ~= "number" or index < 1 or index > #areas or index ~= math.floor(index) or type(area_id) ~= "string" or area_id == "" then
        valid = false
        break
      end

      count = count + 1
    end

    valid = valid and count == #areas
  end

  if not valid then
    if not area_list_failed then
      log("Unable to list areas; keeping existing weather states", "warn")
    end

    area_list_failed = true
    return nil
  end

  area_list_failed = false
  return areas
end

local function read_properties(area_id)
  local result = {}
  local ok, properties = pcall(Net.get_area_custom_properties, area_id)

  if not ok or type(properties) ~= "table" then return nil end

  for name, value in pairs(properties) do
    if type(name) ~= "string" and type(value) == "table" then
      name, value = value.name or value.key, value.value
    elseif type(value) == "table" and value.value ~= nil then
      value = value.value
    end

    if type(name) == "string" then
      local key = name:lower()

      if PROPERTY_NAMES[key] and (not result[key] or name == PROPERTY_NAMES[key]) then
        result[key] = { name = name, value = value }
      end
    end
  end

  return result
end

local function get_property(area_id, properties, name)
  local entry = properties[name]
  return entry and entry.value
end

local function set_property(area_id, properties, name, value)
  local entry = properties[name]
  local actual_name = entry and entry.name or PROPERTY_NAMES[name]
  local text_value = tostring(value)
  local current = get_property(area_id, properties, name)

  if (current == nil and "" or tostring(current)) == text_value then return true end

  local ok, result = pcall(Net.set_area_custom_property, area_id, actual_name, text_value)
  if not ok or result == false then
    log("Unable to update " .. actual_name .. " in area " .. tostring(area_id))
    return false
  end

  properties[name] = { name = actual_name, value = text_value }
  return true
end

local function read_settings(area_id, properties)
  local mode = normalize_text(get_property(area_id, properties, "weather_mode"))
  if not mode or mode == "" then return nil, "missing_mode" end
  if not VALID_MODES[mode] then return nil, "invalid_mode" end

  local settings = { mode = mode }

  if mode == "auto" then
    settings.autopreset = normalize_text(get_property(area_id, properties, "weather_autopreset"))
    return settings
  end

  if mode ~= "sync" then return settings end

  local lat = tonumber(get_property(area_id, properties, "weather_latitude"))
  local lon = tonumber(get_property(area_id, properties, "weather_longitude"))

  if not lat or not lon or lat ~= lat or lon ~= lon or lat < -90 or lat > 90 or lon < -180 or lon > 180 then
    return nil, "invalid_coordinates"
  end

  -- Normalize coordinates so multiple maps at the same position share a fetch.
  settings.latitude = lat
  settings.longitude = lon
  settings.location_key = string.format("%.5f,%.5f", lat, lon)
  return settings
end

local function read_custom_state(area_id, properties)
  local condition = normalize_text(get_property(area_id, properties, "weather_condition"))
  if not VALID_CONDITIONS[condition] then
    return nil, "invalid_or_missing_condition"
  end

  local raw_intensity = normalize_text(get_property(area_id, properties, "weather_intensity"))
  -- Missing, empty or invalid intensity values default to low.
  -- Conditions without variable intensity always remain low.
  local intensity = VALID_INTENSITIES[raw_intensity] and raw_intensity or "low"
  if FIXED_LOW[condition] then intensity = "low" end

  local raw_secondary = get_property(area_id, properties, "weather_secondary_effects")

  local selected = {}

  if type(raw_secondary) == "string" then
    for token in raw_secondary:gmatch("[^,]+") do
      local name = normalize_text(token)

      if VALID_SECONDARY_EFFECTS[name] then
        selected[#selected + 1] = name
      end
    end
  end

  return {
    mode = "cus",
    condition = condition,
    intensity = intensity,
    secondary_effects = effective_secondary_effects(
      condition, selected)
  }
end

-- ============================================
-- AUTO MODE: PRESETS AND SCHEDULE
-- ============================================

local function validate_auto_secondary_choices(condition, entries)
  local mandatory, seen, choices = {}, {}, {}

  if type(entries) ~= "table" then
    return choices
  end

  for _, name in ipairs(weather_effects.get_mandatory_secondary_effects(condition)) do
    mandatory[name] = true
  end

  for _, entry in ipairs(entries) do
    if type(entry) == "table" and type(entry.name) == "string" and VALID_SECONDARY_EFFECTS[entry.name] then
      local name = entry.name

      -- Ignore mandatory and duplicate effects.
      if not mandatory[name] and not seen[name] then
        local chance = tonumber(entry.chance)

        if chance and chance >= 0 and chance <= 100 then
          seen[name] = true

          choices[#choices + 1] = { name = name, chance = chance }
        end
      end
    end
  end

  return choices
end

local function validate_auto_preset(preset)
  if type(preset) ~= "table" or type(preset.times) ~= "table" or type(preset.conditions) ~= "table" then
    return nil, "invalid_autopreset"
  end

  local forecast = tonumber(preset.forecast or 1)

  if not forecast or forecast ~= math.floor(forecast) or forecast < 1 or forecast > MAX_FORECAST then
    return nil, "invalid_auto_forecast"
  end

  local times, seen = {}, {}

  for _, value in ipairs(preset.times) do
    if type(value) ~= "string" then
      return nil, "invalid_auto_time"
    end

    local hour, minute = value:match("^(%d%d):(%d%d)$")
    hour, minute = tonumber(hour), tonumber(minute)

    if not hour or not minute or hour > 23 or minute > 59 then
      return nil, "invalid_auto_time"
    end

    local total = hour * 60 + minute

    if not seen[total] then
      seen[total] = true
      times[#times + 1] = total
    end
  end

  if #times == 0 then
    return nil, "empty_auto_schedule"
  end

  table.sort(times)

  local choices, total_weight = {}, 0

  for _, entry in ipairs(preset.conditions) do
    if type(entry) ~= "table" or not VALID_CONDITIONS[entry.name] then
      return nil, "invalid_auto_condition"
    end

    local weight = tonumber(entry.chance)

    if not weight or weight ~= weight or weight <= 0 or weight == math.huge then
      return nil, "invalid_auto_chance"
    end

    local intensities = {}

    if FIXED_LOW[entry.name] then
      intensities = { "low" }
    else
      if type(entry.intensities) ~= "table" or #entry.intensities == 0 then
        return nil, "missing_auto_intensities"
      end

      for _, intensity in ipairs(entry.intensities) do
        if not VALID_INTENSITIES[intensity] then
          return nil, "invalid_auto_intensity"
        end

        intensities[#intensities + 1] = intensity
      end

      if #intensities == 0 then
        return nil, "missing_auto_intensities"
      end
    end

    total_weight = total_weight + weight

    local secondary = validate_auto_secondary_choices(entry.name, entry.secondary_effects)

    choices[#choices + 1] = {
      name = entry.name,
      chance = weight,
      intensities = intensities,
      secondary_effects = secondary
    }
  end

  if total_weight <= 0 or total_weight == math.huge then
    return nil, "empty_auto_conditions"
  end

  return { times = times, conditions = choices, total_weight = total_weight, forecast = forecast }
end

local function get_valid_auto_preset(name)
  if not name or name == "" then
    return nil, "missing_autopreset"
  end

  local config = RealWeather.auto_config

  if type(config) ~= "table" then
    return nil, "invalid_auto_config"
  end

  if config[name] == nil then
    return nil, "unknown_autopreset"
  end

  return validate_auto_preset(config[name])
end

local function snapshot_auto_preset(preset)
  local snapshot = { forecast = tonumber(preset.forecast or 1), times = {}, conditions = {} }

  for i, time in ipairs(preset.times) do
    snapshot.times[i] = time
  end

  for i, entry in ipairs(preset.conditions) do
    local choice = { name = entry.name, chance = tonumber(entry.chance) }

    if FIXED_LOW[entry.name] then
      choice.intensities = { "low" }
    elseif type(entry.intensities) == "table" then
      choice.intensities = {}

      for j, intensity in ipairs(entry.intensities) do
        choice.intensities[j] = intensity
      end
    end

    if entry.secondary_effects ~= nil then
      choice.secondary_effects = validate_auto_secondary_choices(entry.name, entry.secondary_effects)
    end

    snapshot.conditions[i] = choice
  end

  return snapshot
end

local function mark_auto_preset_for_save(name)
  auto_preset_overrides[name] = snapshot_auto_preset(RealWeather.auto_config[name])
  auto_save_pending = true
end

local function format_auto_slot(date, minutes)
  return string.format("%s@%02d:%02d", date, math.floor(minutes / 60), minutes % 60)
end

-- Returns the most recent scheduled time slot.
-- Uses the OS local timezone.
local function current_auto_slot(times, now)
  local clock = os.date("*t", now)
  local minute = clock.hour * 60 + clock.min
  local selected

  for i = #times, 1, -1 do
    if times[i] <= minute then
      selected = times[i]
      break
    end
  end

  local date = os.date("%Y-%m-%d", now)

  if not selected then
    selected = times[#times]

    date = os.date("%Y-%m-%d", os.time({
      year = clock.year,
      month = clock.month,
      day = clock.day - 1,
      hour = 12,
      min = 0,
      sec = 0
    }))
  end

  return format_auto_slot(date, selected)
end

-- ============================================
-- AUTO MODE: SHARED FORECAST QUEUES AND STORAGE
-- ============================================

local function next_auto_slot(slot, times)
  local year, month, day, hour, minute = slot:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)@(%d%d):(%d%d)$")

  if not year then return nil end

  local current = tonumber(hour) * 60 + tonumber(minute)
  local date = slot:sub(1, 10)

  for _, time in ipairs(times) do
    if time > current then
      return format_auto_slot(date, time)
    end
  end

  -- Next occurrence is on the following calendar day.
  local tomorrow = os.date("%Y-%m-%d", os.time({
    year = tonumber(year),
    month = tonumber(month),
    day = tonumber(day) + 1,
    hour = 12,
    min = 0,
    sec = 0
  }))

  return format_auto_slot(tomorrow, times[1])
end

local function roll_auto_entry(preset)
  local draw = math.random() * preset.total_weight
  local choice = preset.conditions[#preset.conditions]

  for _, entry in ipairs(preset.conditions) do
    draw = draw - entry.chance

    if draw <= 0 then
      choice = entry
      break
    end
  end

  local options = choice.intensities
  local intensity = options[math.random(#options)]

  local secondary = {}

  for _, entry in ipairs(choice.secondary_effects) do
    if entry.chance == 100 or (entry.chance > 0 and math.random() * 100 < entry.chance) then
      secondary[#secondary + 1] = entry.name
    end
  end

  table.sort(secondary)

  return { condition = choice.name, intensity = intensity, secondary_effects = secondary }
end

-- Native AUTO format: length-prefixed strings, numbers and tables.
-- It never executes saved code and requires no JSON library.
local AUTO_DATA_HEADER = "RW_AUTO_V1\n"

local function encode_auto_data(data)
  local seen = {}

  local function encode(value, depth)
    assert(depth <= 32, "AUTO data too deeply nested")
    local kind = type(value)

    if kind == "string" or kind == "number" then
      local raw = kind == "number" and string.format("%.17g", value) or value
      return (kind == "string" and "s" or "n") .. #raw .. ":" .. raw
    end

    assert(kind == "table" and not seen[value], "Invalid AUTO data")
    seen[value] = true

    local records, count = {}, 0

    for key, item in pairs(value) do
      records[#records + 1] = encode(key, depth + 1) .. encode(item, depth + 1)
      count = count + 1
    end

    seen[value] = nil
    return "t" .. count .. ":" .. table.concat(records)
  end

  return AUTO_DATA_HEADER .. encode(data, 0)
end

local function decode_auto_data(contents)
  assert(type(contents) == "string" and #contents <= 16777216 and contents:sub(1, #AUTO_DATA_HEADER) == AUTO_DATA_HEADER,
    "Invalid AUTO data header or file size")

  local pos = #AUTO_DATA_HEADER + 1

  local function decode(depth)
    assert(depth <= 32, "AUTO data too deeply nested")

    local kind = contents:sub(pos, pos)
    local separator = contents:find(":", pos + 1, true)
    assert(separator and separator - pos <= 12, "Invalid AUTO field")

    local count = tonumber(contents:sub(pos + 1, separator - 1))

    assert(count and count >= 0 and count == math.floor(count) and count <= 16777216, "Invalid AUTO field length")

    pos = separator + 1

    if kind == "t" then
      assert(count <= 100000, "AUTO table too large")

      local result = {}

      for _ = 1, count do
        local key = decode(depth + 1)
        local value = decode(depth + 1)

        assert((type(key) == "string" or type(key) == "number") and result[key] == nil, "Invalid or duplicate AUTO key")

        result[key] = value
      end

      return result
    end

    assert(kind == "s" or kind == "n", "Invalid AUTO field type")
    assert(count <= #contents - pos + 1, "Truncated AUTO field")

    local raw = contents:sub(pos, pos + count - 1)
    pos = pos + count

    if kind == "s" then return raw end

    local number = tonumber(raw)

    assert(number and number == number and number ~= math.huge and number ~= -math.huge, "Invalid AUTO number")

    return number
  end

  local data = decode(0)

  assert(pos == #contents + 1, "Unexpected AUTO trailing data")

  return data
end

-- The third return value indicates whether the file was opened.
local function read_auto_file(path)
  if type(io) ~= "table" or type(io.open) ~= "function" then
    return nil, "io_unavailable", false
  end

  local file, err = io.open(path, "rb")
  if not file then return nil, tostring(err or "not_found"), false end

  local function invalid(reason)
    return nil, reason, true
  end

  local ok, contents = pcall(function()
    local data = assert(file:read("*a"))
    assert(file:close())
    return data
  end)

  if not ok then
    pcall(function() file:close() end)
    return invalid("read_failed: " .. tostring(contents))
  end

  local decoded, saved = pcall(decode_auto_data, contents)

  if not decoded or type(saved) ~= "table" or saved.version ~= 1 or type(saved.presets) ~= "table" then
    return invalid("invalid_data_or_version")
  end

  local revision = saved.revision

  if type(revision) ~= "number" or revision ~= math.floor(revision) or revision < 0 or revision > MAX_REVISION then
    return invalid("invalid_revision")
  end

  local overrides = saved.preset_overrides or {}
  local selections = saved.area_presets or {}

  if type(overrides) ~= "table" or type(selections) ~= "table" then
    return invalid("invalid_preset_metadata")
  end

  -- Validate persisted preset configurations.
  for name, preset in pairs(overrides) do
    if type(name) ~= "string" or name == "" then
      return invalid("invalid_override_name")
    end

    local valid, reason = validate_auto_preset(preset)

    if not valid then
      return invalid("invalid_override: " .. name .. " (" .. reason .. ")")
    end
  end

  -- Validate saved area preset selections.
  for area_id, name in pairs(selections) do
    if type(area_id) ~= "string" or type(name) ~= "string" or name == "" then
      return invalid("invalid_area_preset")
    end
  end

  local restored = {}

  for name, queue in pairs(saved.presets) do
    if type(name) ~= "string"
        or type(queue) ~= "table"
        or type(queue.slot) ~= "string"
        or type(queue.schedule) ~= "string"
        or type(queue.forecast) ~= "table"
        or #queue.forecast < 1
        or #queue.forecast > MAX_FORECAST then
      return invalid("invalid_preset: " .. tostring(name))
    end

    local y, m, d, h, min = queue.slot:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)@(%d%d):(%d%d)$")

    y, m, d = tonumber(y), tonumber(m), tonumber(d)
    h, min = tonumber(h), tonumber(min)

    if not y or y < 1 or m < 1 or m > 12 or d < 1 or d > 31 or h > 23 or min > 59 then
      return invalid("invalid_slot: " .. name)
    end

    local midday = os.time({ year = y, month = m, day = d, hour = 12, min = 0, sec = 0 })

    if not midday or os.date("%Y-%m-%d", midday) ~= queue.slot:sub(1, 10) then
      return invalid("invalid_slot_date: " .. name)
    end

    local schedule_times, previous, matches_slot = {}, -1, false

    for part in queue.schedule:gmatch("[^,]+") do
      local minute = tonumber(part)

      if not minute or minute ~= math.floor(minute) or minute <= previous or minute > 1439 then
        return invalid("invalid_schedule: " .. name)
      end

      schedule_times[#schedule_times + 1] = minute
      previous = minute

      if minute == h * 60 + min then
        matches_slot = true
      end
    end

    if not matches_slot or table.concat(schedule_times, ",") ~= queue.schedule then
      return invalid("invalid_schedule: " .. name)
    end

    local forecast = {}

    for _, item in ipairs(queue.forecast) do
      if type(item) ~= "table" or not VALID_CONDITIONS[item.condition] or not VALID_INTENSITIES[item.intensity] or (FIXED_LOW[item.condition] and item.intensity ~= "low") then
        return invalid("invalid_weather: " .. name)
      end

      local secondary = copy_secondary_names(item.secondary_effects)

      forecast[#forecast + 1] = { condition = item.condition, intensity = item.intensity, secondary_effects = secondary }
    end

    restored[name] = { slot = queue.slot, schedule = queue.schedule, forecast = forecast }
  end

  return restored, revision, true, overrides, selections
end

-- Find the newest valid snapshot, including interrupted writes.
-- Equal revisions prefer the main file, then temporary files, then backups.
local function find_latest_auto_file()
  local paths = { AUTO_SAVE_PATH, AUTO_TEMP_PATH, AUTO_SECOND_TEMP_PATH, AUTO_BACKUP_PATH, AUTO_OLD_BACKUP_PATH }
  local best_data, best_revision, best_path, found_file
  local best_overrides, best_selections

  for _, path in ipairs(paths) do
    local data, revision, exists, overrides, selections = read_auto_file(path)

    found_file = found_file or exists

    if data and (not best_data or revision > best_revision) then
      best_data = data
      best_revision = revision
      best_path = path
      best_overrides = overrides
      best_selections = selections
    end
  end

  return best_data, best_revision, best_path, found_file, best_overrides, best_selections
end

local function auto_file_operation(operation, path, target, label)
  local ok, err

  if target then
    ok, err = operation(path, target)
  else
    ok, err = operation(path)
  end

  if not ok then
    log("AUTO " .. label .. ": " .. tostring(err))
  end

  return ok ~= nil and ok ~= false
end


local function save_auto_queues()
  if type(io) ~= "table" or type(io.open) ~= "function" then
    log("AUTO persistence unavailable: io.open is disabled")
    return false
  end

  local _, latest_revision, latest_path = find_latest_auto_file()
  local next_revision = math.max(auto_revision, latest_revision or 0) + 1

  if next_revision > MAX_REVISION then
    log("AUTO revision limit reached")
    return false
  end

  -- Preserve the latest recovered temporary snapshot.
  local staging = latest_path == AUTO_TEMP_PATH and AUTO_SECOND_TEMP_PATH or AUTO_TEMP_PATH

  local ok, encoded = pcall(encode_auto_data, {
    version = 1,
    revision = next_revision,
    presets = auto_queues,
    preset_overrides = auto_preset_overrides,
    area_presets = saved_area_presets
  })

  if not ok or type(encoded) ~= "string" then
    log("AUTO save encode error: " .. tostring(encoded))
    return false
  end

  local file, err = io.open(staging, "wb")

  if not file then
    log("AUTO temporary save error: " .. tostring(err))
    return false
  end

  local written, write_error = pcall(function()
    assert(file:write(encoded))
    assert(file:flush())
    assert(file:close())
  end)

  if not written then
    pcall(function() file:close() end)
    log("AUTO temporary write error: " .. tostring(write_error))
    return false
  end

  -- Validate before rotating backups.
  local staged, staged_revision = read_auto_file(staging)

  if not staged or staged_revision ~= next_revision then
    log("AUTO temporary file validation failed")
    return false
  end

  local main_valid, _, main_exists = read_auto_file(AUTO_SAVE_PATH)
  local backup_valid, backup_revision, backup_exists = read_auto_file(AUTO_BACKUP_PATH)
  local old_valid, old_revision, old_exists = read_auto_file(AUTO_OLD_BACKUP_PATH)

  local function remove(path, label)
    return auto_file_operation(os.remove, path, nil, label)
  end

  local function move(from, to, label)
    return auto_file_operation(os.rename, from, to, label)
  end

  -- Rotate the existing snapshots.
  if main_valid then
    if backup_exists then
      if not backup_valid or (old_valid and old_revision > backup_revision) then
        if not remove(AUTO_BACKUP_PATH, "stale backup removal error") then return false end
      else
        if old_exists and not remove(AUTO_OLD_BACKUP_PATH, "older backup removal error") then return false end
        if not move(AUTO_BACKUP_PATH, AUTO_OLD_BACKUP_PATH, "backup archive error") then return false end
      end
    end

    if not move(AUTO_SAVE_PATH, AUTO_BACKUP_PATH, "main backup rotation error") then return false end
  elseif main_exists then
    if not remove(AUTO_SAVE_PATH, "corrupt main removal error") then return false end
  end

  -- Install the validated temporary file.
  if not move(staging, AUTO_SAVE_PATH, "save installation error") then
    if main_valid then move(AUTO_BACKUP_PATH, AUTO_SAVE_PATH, "main rollback error") end
    return false
  end

  local installed, installed_revision = read_auto_file(AUTO_SAVE_PATH)

  if not installed or installed_revision ~= next_revision then
    log("AUTO installed file failed validation")
    return false
  end

  auto_revision = next_revision

  -- Remove an obsolete old backup only when a newer backup exists.
  local current_backup, current_revision = read_auto_file(AUTO_BACKUP_PATH)
  local old_backup, older_revision = read_auto_file(AUTO_OLD_BACKUP_PATH)

  if old_backup and current_backup and current_revision >= older_revision then
    remove(AUTO_OLD_BACKUP_PATH, "old backup cleanup error")
  end

  return true
end


-- Retry failed saves without requiring another weather change.
local function persist_auto_queues(now)
  if not auto_save_pending then return end

  now = now or os.time()

  if now < next_auto_save_retry then return end

  if save_auto_queues() then
    auto_save_pending = false
    next_auto_save_retry = 0
  else
    next_auto_save_retry = now + AUTO_SAVE_RETRY
  end
end

-- Restore the main file, temporary file or backup.
local function load_auto_queues()
  if type(io) ~= "table" or type(io.open) ~= "function" then
    log("AUTO persistence unavailable: io.open is disabled")
    return
  end

  local forecast, revision, path, found, overrides, selections = find_latest_auto_file()

  if not forecast then
    if found then log("AUTO files invalid; new forecasts will be generated") end
    return
  end

  auto_queues = forecast
  auto_revision = revision

  auto_preset_overrides = overrides or {}
  saved_area_presets = selections or {}

  -- Restore edited preset configurations before any new weather rolls.
  for name, preset in pairs(auto_preset_overrides) do
    RealWeather.auto_config[name] = snapshot_auto_preset(preset)
  end

  if path ~= AUTO_SAVE_PATH then
    log("AUTO forecasts recovered from " .. path .. " (revision " .. tostring(revision) .. ")", "warn")

    auto_save_pending = true
    next_auto_save_retry = 0
  end
end

-- One shared weather queue per preset.
local function get_auto_state(settings, now)
  local name = settings.autopreset
  local valid, reason = get_valid_auto_preset(name)

  if not valid then return nil, reason end

  local slot = current_auto_slot(valid.times, now)
  local schedule = table.concat(valid.times, ",")
  local queue = auto_queues[name]
  local changed = false

  if not queue then
    -- First use: create a queue for this preset.
    queue = { slot = slot, schedule = schedule, forecast = {} }

    auto_queues[name] = queue
    changed = true
  elseif queue.schedule ~= schedule then
    -- Schedule changed: preserve existing forecasts.
    queue.schedule = schedule
    queue.slot = slot
    changed = true
  elseif queue.slot > slot then
    -- Clock rollback: regenerate the entire forecast.
    log("AUTO clock rollback detected for '" ..
      name .. "': " .. queue.slot .. " -> " .. slot .. ". Regenerating forecast.")

    queue.slot = slot
    queue.schedule = schedule
    queue.forecast = {}
    changed = true
  elseif queue.slot < slot then
    -- Advance through all scheduled occurrences that have passed.
    -- There is no need to simulate more than the old queue length:
    -- after that, every entry necessarily comes from a new roll.
    local cursor = queue.slot
    local advances = 0

    while cursor < slot and advances < #queue.forecast do
      local next_slot = next_auto_slot(cursor, valid.times)

      if not next_slot or next_slot > slot then break end

      cursor = next_slot
      advances = advances + 1
    end

    local count = #queue.forecast
    local remaining = count - advances

    -- Shift remaining forecasts only once.
    for i = 1, remaining do
      queue.forecast[i] = queue.forecast[i + advances]
    end

    -- Fill expired slots with new weather rolls.
    for i = remaining + 1, count do
      queue.forecast[i] = roll_auto_entry(valid)
    end

    queue.slot = slot
    changed = true
  end

  -- Existing forecasts are NEVER rerolled because conditions,
  -- intensities or probabilities changed.
  -- Only resize the queue when forecast length changes.

  while #queue.forecast > valid.forecast do
    table.remove(queue.forecast)
    changed = true
  end

  while #queue.forecast < valid.forecast do
    queue.forecast[#queue.forecast + 1] = roll_auto_entry(valid)
    changed = true
  end

  if changed then auto_save_pending = true end

  local current = queue.forecast[1]

  return {
    mode = "auto",
    condition = current.condition,
    intensity = current.intensity,
    secondary_effects = effective_secondary_effects(current.condition, current.secondary_effects),
    autopreset = name,
    auto_slot = queue.slot
  }
end

-- ============================================
-- STATE AND CHANGE NOTIFICATIONS
-- ============================================

local function copy_table(value)
  if type(value) ~= "table" then return nil end

  local result = {}

  for key, field in pairs(value) do
    result[key] = field
  end

  if value.secondary_effects then
    result.secondary_effects = copy_secondary_names(value.secondary_effects)
  end

  return result
end

local function notify_change(area_id, state, previous)
  for _, callback in pairs(change_listeners) do
    local ok, err = pcall(callback, area_id, copy_table(state), copy_table(previous))
    if not ok then log("Weather listener failed: " .. tostring(err)) end
  end
end

local function same_secondary_effects(a, b)
  a, b = a or {}, b or {}

  if #a ~= #b then return false end

  for i, name in ipairs(a) do
    if name ~= b[i] then
      return false
    end
  end

  return true
end

local function update_state(area_id, state, published)
  local previous = area_states[area_id]
  area_states[area_id] = state

  if published ~= nil then
    area_property_write_status[area_id] = published
  elseif not state then
    area_property_write_status[area_id] = nil
  end

  -- Notify on real state changes, not on every periodic scan.
  if not previous and not state then return end
  if previous and state
      and previous.mode == state.mode
      and previous.autopreset == state.autopreset
      and previous.auto_slot == state.auto_slot
      and previous.fixed_date == state.fixed_date
      and previous.condition == state.condition
      and previous.intensity == state.intensity
      and same_secondary_effects(previous.secondary_effects, state.secondary_effects)
      and previous.code == state.code
      and previous.location_key == state.location_key
      and previous.observed_at == state.observed_at
      and previous.has_hail == state.has_hail
      and previous.temperature == state.temperature
      and previous.wind_speed == state.wind_speed
      and previous.wind_direction == state.wind_direction
      and previous.cloud_cover == state.cloud_cover
      and previous.visibility == state.visibility then
    return
  end

  notify_change(area_id, state, previous)
end

local function write_weather_properties(area_id, properties, condition, intensity)
  local condition_ok = set_property(area_id, properties, "weather_condition", condition)
  local intensity_ok = set_property(area_id, properties, "weather_intensity", intensity)
  return condition_ok and intensity_ok
end

local function publish_weather_state(area_id, properties, state)
  local published = write_weather_properties(area_id, properties, state and state.condition or "",
    state and state.intensity or "")

  local secondary_ok = set_property(area_id, properties, "weather_secondary_effects",
    table.concat(state and state.secondary_effects or {}, ", "))

  published = published and secondary_ok
  update_state(area_id, state, published)

  return published
end

-- ============================================
-- OPEN-METEO RESPONSE AND FETCHING
-- ============================================

local function parse_response(response)
  if type(response) ~= "table" or tonumber(response.status) ~= 200 or type(response.body) ~= "string" then return nil end

  local ok, body = pcall(json.decode, response.body)
  if not ok or type(body) ~= "table" or type(body.current) ~= "table" then return nil end

  local current = body.current
  local code = tonumber(current.weather_code)
  local mapped = code and WMO[code]
  if not mapped then return nil end

  return {
    mode = "sync",
    condition = mapped[1],
    intensity = mapped[2],
    secondary_effects = effective_secondary_effects(mapped[1]),
    code = code,
    has_hail = (code == 96 or code == 99),
    temperature = tonumber(current.temperature_2m),
    wind_speed = tonumber(current.wind_speed_10m),
    wind_direction = tonumber(current.wind_direction_10m),
    cloud_cover = tonumber(current.cloud_cover),
    visibility = tonumber(current.visibility),
    observed_at = current.time
  }
end

local function make_url(latitude, longitude)
  return API_URL
      .. "?latitude=" .. string.format("%.5f", latitude)
      .. "&longitude=" .. string.format("%.5f", longitude)
      .. "&current=weather_code,temperature_2m,wind_speed_10m,"
      .. "wind_direction_10m,cloud_cover,visibility"
      .. "&temperature_unit=celsius&wind_speed_unit=kmh"
      .. "&timezone=UTC&forecast_days=1"
end

local function apply_sync_state(area_id, properties, settings, observation)
  local state = copy_table(observation)
  state.location_key = settings.location_key

  return publish_weather_state(area_id, properties, state)
end

-- Recheck live area settings before applying a SYNC observation.
local function apply_to_matching_areas(location_key, observation)
  local areas = list_weather_areas()

  if not areas then return end

  for _, area_id in ipairs(areas) do
    local properties = read_properties(area_id)

    if not properties then
      report_issue(area_id, "property_read_failed")
    else
      local settings = read_settings(area_id, properties)

      if settings and settings.mode == "sync" and settings.location_key == location_key then
        if apply_sync_state(area_id, properties, settings, observation) then
          clear_issue(area_id)
        else
          report_issue(area_id, "sync_property_update_failed")
        end
      end
    end
  end
end

-- Report an outage only once until a valid response is received.
local function report_outage(entry, key, reason)
  if entry.outage_reported then return end

  local status = entry.observation and "Keeping last valid weather." or "No valid weather cached."

  log("Open-Meteo unavailable for " .. key .. " (" .. tostring(reason) .. "). " .. status, "warn")

  entry.outage_reported = true
end

local function request_location(settings, force)
  if not Async or not Async.request or not Async.await or not Async.promisify then
    return false, "async_unavailable"
  end

  local key = settings.location_key
  local entry = location_cache[key]

  if not entry then
    entry = {}
    location_cache[key] = entry
  end

  local now = os.time()
  entry.last_used = now

  if entry.pending and now - entry.pending.started < REQUEST_TIMEOUT then
    return true, "request_pending"
  end
  -- Expire stalled requests and preserve the last valid observation.
  if entry.pending then
    entry.pending = nil
    report_outage(entry, key, "request timeout")
  end

  if not force and entry.observation and entry.fetched_at and now - entry.fetched_at < FETCH_INTERVAL then
    return true, "cache_fresh"
  end

  if entry.next_attempt and now < entry.next_attempt then
    return false, "rate_limited"
  end

  local token = { started = now }
  entry.pending = token
  entry.next_attempt = now + FORCE_COOLDOWN

  local function fetch()
    local ok, response = pcall(function()
      return Async.await(Async.request(make_url(settings.latitude, settings.longitude)))
    end)

    if entry.pending ~= token then return end
    entry.pending = nil

    local observation = ok and parse_response(response) or nil

    if not observation then
      entry.next_attempt = os.time() + RETRY_INTERVAL

      local reason = not ok and tostring(response) or "invalid or unsupported API response"

      report_outage(entry, key, reason)
      return
    end

    if entry.outage_reported then
      log("Open-Meteo connection restored for " .. key, "info")
      entry.outage_reported = nil
    end

    entry.observation = observation
    entry.fetched_at = os.time()
    entry.next_attempt = entry.fetched_at + FORCE_COOLDOWN
    apply_to_matching_areas(key, observation)
  end

  local started, err = pcall(function()
    Async.promisify(coroutine.create(fetch))
  end)

  if not started then
    entry.pending = nil
    entry.next_attempt = os.time() + RETRY_INTERVAL

    report_outage(entry, key, "request failed: " .. tostring(err))
    return false, "request_failed"
  end

  return true, "request_started"
end

-- ============================================
-- PUBLIC API
-- ============================================

function RealWeather.get_mode(area_id)
  local properties = read_properties(area_id)

  if not properties then
    return nil, "property_read_failed"
  end

  local mode = normalize_text(get_property(area_id, properties, "weather_mode"))

  return VALID_MODES[mode] and mode or nil
end

function RealWeather.set_mode(area_id, mode)
  mode = normalize_text(mode)

  if not VALID_MODES[mode] then
    return false, "invalid_mode"
  end

  local properties = read_properties(area_id)

  if not properties then
    report_issue(area_id, "property_read_failed")
    return false, "property_read_failed"
  end

  if not set_property(area_id, properties, "weather_mode", mode) then
    return false, "mode_update_failed"
  end

  -- Immediately update the weather and visual effects.
  return RealWeather.refresh_area(area_id)
end

function RealWeather.get_state(area_id)
  return copy_table(area_states[area_id])
end

function RealWeather.get_property_write_status(area_id)
  return area_property_write_status[area_id]
end

-- Returning nil as new_state means Real Weather is no longer managing the area.
function RealWeather.on_change(callback)
  assert(type(callback) == "function", "Expected a weather callback function")
  next_listener_id = next_listener_id + 1
  local slot = next_listener_id
  change_listeners[slot] = callback
  return function() change_listeners[slot] = nil end
end

function RealWeather.refresh_area(area_id, force)
  local properties = read_properties(area_id)

  if not properties then
    report_issue(area_id, "property_read_failed")
    return false, "property_read_failed"
  end

  local mode = normalize_text(get_property(area_id, properties, "weather_mode"))

  -- Restore saved preset when an area first appears.
  local saved_preset = known_area_presets[area_id] == nil and saved_area_presets[area_id]

  local restore_failed = false

  if saved_preset and not set_property(area_id, properties, "weather_autopreset", saved_preset) then
    restore_failed = true

    -- Prevent AUTO from using the wrong preset.
    if mode == "auto" then
      report_issue(area_id, "auto_preset_restore_failed")
      return false, "auto_preset_restore_failed"
    end
  end

  -- Detect changes made while the server is running.
  local selected = normalize_text(get_property(area_id, properties, "weather_autopreset"))

  local seen = selected or false

  if known_area_presets[area_id] ~= nil and known_area_presets[area_id] ~= seen then
    saved_area_presets[area_id] = selected ~= "" and selected or nil
    auto_save_pending = true
  end

  -- Retry restoring the preset on the next refresh if it failed.
  if not restore_failed then
    known_area_presets[area_id] = seen
  end

  local settings, reason = read_settings(area_id, properties)

  auto_areas[area_id] = settings and settings.mode == "auto" or nil

  -- Disable SYNC without JSON, even when coordinates are invalid.
  if mode == "sync" and not json then
    local cleared = publish_weather_state(area_id, properties, nil)

    if not cleared then
      report_issue(area_id, "sync_json_unavailable; sync_property_update_failed")
      return false, "sync_property_update_failed"
    end

    report_issue(area_id, "sync_json_unavailable")
    return false, "sync_json_unavailable"
  end

  if not settings then
    if reason == "invalid_coordinates" then
      local cleared = publish_weather_state(area_id, properties, nil)

      if not cleared then
        report_issue(area_id, "invalid_coordinates; sync_property_update_failed")

        return false, "sync_property_update_failed"
      end
    else
      update_state(area_id, nil)
    end

    -- Missing configuration is normal: leave unconfigured maps untouched.
    if reason == "missing_mode" then
      clear_issue(area_id)
    else
      report_issue(area_id, reason)
    end

    return false, reason
  end

  if settings.mode == "off" then
    -- Remove visuals even if property writes fail.
    local cleared = publish_weather_state(area_id, properties, nil)

    if not cleared then
      report_issue(area_id, "off_property_update_failed")
      return false, "off_property_update_failed"
    end

    clear_issue(area_id)
    return true, "off"
  end


  if settings.mode == "auto" then
    local now = os.time()

    local state, auto_error = get_auto_state(settings, now)

    if not state then
      state = { mode = "auto", condition = "clear", intensity = "low", autopreset = settings.autopreset }
    end

    -- Special date overrides the preset weather.
    local today = os.date("%Y-%m-%d", now)

    local fixed = get_fixed_auto_weather(today)

    if fixed then
      state.condition = fixed.condition
      state.intensity = fixed.intensity
      state.fixed_date = fixed.fixed_date
      state.secondary_effects = fixed.secondary_effects
    end

    state.secondary_effects = state.secondary_effects or {}
    local fallback_detail = " (fallback: " .. state.condition .. ")"

    -- Publish the state and verify map property updates.
    local published = publish_weather_state(area_id, properties, state)

    if not published then
      local issue = "auto_property_update_failed"

      if auto_error then
        issue = issue .. "; " .. tostring(auto_error) .. fallback_detail
      end

      report_issue(area_id, issue)
      return false, "auto_property_update_failed"
    end

    if auto_error then
      report_issue(area_id, tostring(auto_error) .. fallback_detail)
    else
      clear_issue(area_id)
    end

    return true, auto_error and "auto_fallback" or "auto"
  end

  if settings.mode == "cus" then
    area_property_write_status[area_id] = nil
    local state, custom_error = read_custom_state(area_id, properties)
    if not state then
      update_state(area_id, nil)
      report_issue(area_id, custom_error)
      return false, custom_error
    end

    update_state(area_id, state)
    clear_issue(area_id)
    return true, "cus"
  end

  -- sync: retrieve the latest observation shared by this location.
  local entry = location_cache[settings.location_key]
  local publish_ok = true

  if entry and entry.observation then
    publish_ok = apply_sync_state(area_id, properties, settings, entry.observation)
  else
    -- Clear inherited weather and retry failed property cleanup.
    local previous = area_states[area_id]

    if not previous or previous.mode ~= "sync" or previous.location_key ~= settings.location_key then
      publish_ok = publish_weather_state(area_id, properties, nil)
    end
  end

  -- Continue fetching weather even if property publication fails.
  local success, fetch_reason = request_location(settings, force == true)

  if not publish_ok then
    report_issue(area_id, "sync_property_update_failed")
    return false, "sync_property_update_failed"
  end

  if not success and fetch_reason ~= "rate_limited" then
    report_issue(area_id, fetch_reason)
  else
    clear_issue(area_id)
  end

  return success, fetch_reason
end

-- Remove cached data that is no longer used by existing areas.
local function cleanup_weather_cache(areas, now)
  local active = {}

  for _, area_id in ipairs(areas) do
    active[area_id] = true
  end

  -- Clear weather states belonging to removed areas.
  for area_id in pairs(area_states) do
    if not active[area_id] then
      update_state(area_id, nil)
    end
  end

  -- Remove auxiliary data belonging to removed areas.
  for _, cache in ipairs({ area_errors, auto_areas, area_property_write_status, known_area_presets }) do
    for area_id in pairs(cache) do
      if not active[area_id] then
        cache[area_id] = nil
      end
    end
  end

  if not RealWeather.cache_cleanup.enabled then return end

  -- Validate cache expiration configuration.
  local ttl = tonumber(RealWeather.cache_cleanup.unused_after)

  if not ttl or ttl ~= ttl or ttl <= 0 or ttl == math.huge then return end

  -- Remove coordinates that have not been used recently.
  for key, entry in pairs(location_cache) do
    if entry.last_used and now - entry.last_used >= ttl then
      entry.pending = nil
      location_cache[key] = nil
    end
  end
end

-- Unified weather update manager.
local function run_weather_updates(now, full_scan, check_auto, force)
  local updated = {}

  -- Process full area scans.
  if full_scan then
    local areas = list_weather_areas()

    if areas then
      for _, area_id in ipairs(areas) do
        RealWeather.refresh_area(area_id, force)
        updated[area_id] = true
      end

      cleanup_weather_cache(areas, now)
    end
  end

  -- Update AUTO areas without refreshing processed areas twice.
  if check_auto then
    for area_id in pairs(auto_areas) do
      if not updated[area_id] then
        RealWeather.refresh_area(area_id, force)
      end
    end
  end

  -- Persist changes after the update cycle.
  persist_auto_queues(now)
end

-- Public full refresh.
function RealWeather.refresh_all(force)
  run_weather_updates(os.time(), true, false, force)
end

-- Shared preset update workflow.
local function apply_preset_to_areas(name, reset_queue)
  local areas = list_weather_areas()

  if not areas then
    return false, 0, 0, "area_list_failed"
  end

  -- Identify affected areas before modifying the forecast.
  local targets = {}

  for _, area_id in ipairs(areas) do
    local properties = read_properties(area_id)

    if not properties then
      report_issue(area_id, "property_read_failed")
      return false, 0, 0, "property_read_failed"
    end

    local settings = read_settings(area_id, properties)

    if settings and settings.mode == "auto" and settings.autopreset == name then
      targets[#targets + 1] = area_id
    end
  end

  if reset_queue then
    auto_queues[name] = nil
  end

  mark_auto_preset_for_save(name)

  local updated, failed = 0, 0

  for _, area_id in ipairs(targets) do
    local success, result = RealWeather.refresh_area(area_id)

    if success and result == "auto" then
      updated = updated + 1
    else
      failed = failed + 1
    end
  end

  persist_auto_queues(os.time())

  return failed == 0, updated, failed
end

-- Apply externally edited or created presets immediately.
function RealWeather.refresh_preset(preset_name)
  local name = normalize_text(preset_name)

  if not name or name == "" then
    return false, 0, 0, "invalid_autopreset"
  end

  local valid, reason = get_valid_auto_preset(name)

  if not valid then
    return false, 0, 0, reason
  end

  return apply_preset_to_areas(name, false)
end

-- Save preset changes without refreshing maps or forecasts.
function RealWeather.save_preset(preset_name)
  local name = normalize_text(preset_name)
  local valid, reason = get_valid_auto_preset(name)

  if not valid then
    return false, reason
  end

  -- Save the modified preset configuration.
  mark_auto_preset_for_save(name)

  -- Persist without changing the current weather.
  persist_auto_queues(os.time())

  return true, nil, not auto_save_pending
end

-- Discard a preset's forecast.
-- Generate a new queue only when an area uses the preset.
function RealWeather.reset_preset_forecast(preset_name)
  local name = normalize_text(preset_name)
  local valid, reason = get_valid_auto_preset(name)

  if not valid then
    return false, 0, 0, reason
  end

  return apply_preset_to_areas(name, true)
end

-- Return an independent copy of a map's preset forecast.
function RealWeather.get_forecast(area_id)
  local properties = read_properties(area_id)

  if not properties then
    return nil, "property_read_failed"
  end

  local settings = read_settings(area_id, properties)

  if not settings or settings.mode ~= "auto" then
    return nil, "not_auto"
  end

  -- Refresh first because this may restore a saved preset.
  local success, refresh_reason = RealWeather.refresh_area(area_id)

  if not success and refresh_reason ~= "auto_property_update_failed" then
    return nil, refresh_reason
  end

  -- Use the preset actually applied to the map.
  local state = area_states[area_id]

  if not state or state.mode ~= "auto" then
    return nil, "not_auto"
  end

  local name = state.autopreset
  local valid, reason = get_valid_auto_preset(name)

  if not valid then return nil, reason end

  local queue = auto_queues[name]

  if not queue then
    return nil, "forecast_unavailable"
  end

  local entries = {}
  local slot = queue.slot
  local today = os.date("%Y-%m-%d")

  for index, item in ipairs(queue.forecast) do
    local effective_date = index == 1 and today or slot:sub(1, 10)
    local fixed = get_fixed_auto_weather(effective_date)
    local weather = fixed or item

    entries[#entries + 1] = {
      time = slot,
      condition = weather.condition,
      intensity = weather.intensity,
      fixed_date = fixed and fixed.fixed_date or nil,
      secondary_effects = effective_secondary_effects(weather.condition, weather.secondary_effects)
    }

    slot = next_auto_slot(slot, valid.times)
  end

  return { preset = name, forecast = entries }
end

function RealWeather.get_supported_conditions()
  return copy_table(SUPPORTED_CONDITIONS)
end

RealWeather.on_change(function(area_id, state)
  weather_effects.set_weather(area_id, state)
end)

-- Unified weather scheduler.
Net:on("tick", function()
  local now = os.time()

  -- Handle system clock rollback.
  if last_tick_time and now < last_tick_time then
    next_scan = 0
    next_auto_check = 0

    if auto_save_pending then
      next_auto_save_retry = 0
    end

    -- Reset SYNC cache timers.
    for _, entry in pairs(location_cache) do
      entry.fetched_at = nil
      entry.next_attempt = nil
      entry.pending = nil
      entry.last_used = now
    end
  end

  last_tick_time = now

  -- Periodic full scan.
  local full_scan = now >= next_scan

  if full_scan then
    next_scan = now + AREA_SCAN_INTERVAL
  end

  -- Scheduled AUTO forecast check.
  local check_auto = now >= next_auto_check

  if check_auto then
    local seconds = os.date("*t", now).sec

    next_auto_check = now + math.max(1, 60 - seconds)
  end

  -- Process all due updates through one manager.
  if full_scan or check_auto then
    run_weather_updates(now, full_scan, check_auto)
  else
    -- Retry pending persistence even without weather changes.
    persist_auto_queues(now)
  end
end)

-- Restore forecasts before publishing weather to any map.
load_auto_queues()

-- Initialize all configured areas on server startup.
RealWeather.refresh_all()

-- Initialize scheduled checks without repeating startup updates.
local now = os.time()

next_scan = now + AREA_SCAN_INTERVAL
next_auto_check = now + math.max(1, 60 - os.date("*t", now).sec)

rawset(_G, "__real_weather_initialized", RealWeather)
return RealWeather
