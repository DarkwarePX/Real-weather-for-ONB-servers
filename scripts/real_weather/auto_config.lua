--[[
  RealWeather - AUTO Configuration

  Presets and special dates.
  Fixed dates have priority over all AUTO presets.

  MM-DD       = repeats every year
  YYYY-MM-DD  = applies to a specific year
]]

return {

  -- ============================================
  -- AUTO PRESETS
  -- ============================================

  presets = {

    auto_preset1 = {
      forecast = 7,
      times = { "00:00" },

      conditions = {
        { name = "clear", chance = 50 },
        { name = "rain",  chance = 16.67, intensities = { "low" },    secondary_effects = { { name = "lightning", chance = 10 } } },
        { name = "rain",  chance = 16.67, intensities = { "medium" }, secondary_effects = { { name = "lightning", chance = 10 } } },
        { name = "rain",  chance = 16.66, intensities = { "high" },   secondary_effects = { { name = "lightning", chance = 10 } } }
      }
    },

    auto_preset2 = {
      forecast = 4,
      times = { "06:00", "18:00" },

      conditions = {
        { name = "clear", chance = 50 },
        { name = "snow",  chance = 16.67, intensities = { "low" } },
        { name = "snow",  chance = 16.67, intensities = { "medium" } },
        { name = "snow",  chance = 16.66, intensities = { "high" } }
      }
    },

  },

  -- ============================================
  -- SPECIAL DATES
  -- ============================================

  fixed_dates = {

    -- Christmas: every year
    ["12-25"] = { condition = "snow_grains", intensity = "low" },

    -- Halloween: every year
    ["10-31"] = { condition = "fog", intensity = "low", secondary_effects = { "blood_moon" } },

    -- Example of a specific date:
    -- ["2027-01-01"] = {condition = "thunderstorm", intensity = "high"}

  }
}
