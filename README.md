# real_weather

### Custom Dependency Paths

The default dependency paths can be changed if your server uses a different directory structure.

To change them, open `scripts/real_weather/main.lua` and locate the corresponding dependency loading instructions near the beginning of the file.

#### JSON dependency

Default:

```lua
local json_loaded, json = pcall(require, "scripts/libs/json")
```

For example, if your JSON library is located at `scripts/custom_libs/json.lua`, change it to:

```lua
local json_loaded, json = pcall(require, "scripts/custom_libs/json")
```

#### Logger dependency

Default:

```lua
local loaded, shared = pcall(require, "scripts/logger/logger")
```

For example, if your logger is located at `scripts/custom_libs/logger.lua`, change it to:

```lua
local loaded, shared = pcall(require, "scripts/custom_libs/logger")
```

Do not include the `.lua` extension in the module paths.

Changing these paths does not affect the optional nature of these dependencies. The replacement libraries must still provide the expected interfaces.

Restart the server after changing the dependency paths.

**NOTE:**Real Daytime does not require a dependency path because its integration relies exclusively on map Custom Properties.

## Introduction

**real_weather** is a dynamic weather system developed for OpenNetBattle servers.

Its current purpose is to manage the weather conditions of server areas using four different modes:

- `sync` — Uses real-world weather information obtained from Open-Meteo. Requires the optional JSON library
- `cus` — Uses custom weather conditions configured individually for each map.
- `auto` — Automatically generates weather conditions based on configurable presets, probabilities, and schedules.
- `off` — Disables weather management for the selected area and clears its weather-state properties.

Based on the selected mode, the system determines the current weather condition, its intensity, and its secondary effects. Visual effects are handled separately, allowing weather-dependent gameplay even when a condition has no dedicated animation or a visual effect is restricted to a particular time of day.

The system also exposes the current weather through custom map properties. These properties can be read by other scripts, allowing the server to create events, encounters, environmental interactions, or other systems that depend on weather conditions.

Different maps can use different weather modes simultaneously, but each map can use only one weather mode at a time.

For example, one map can synchronize its weather with a real-world location, another can have permanent heavy rain, and another can generate random weather based on a preset.

Maps using the same AUTO preset share the same weather forecast, while maps using the same geographical coordinates in SYNC mode can share cached meteorological data.

The system also includes weather forecast persistence, automatic backup recovery, API caching, and optional logging support in the main module.

### Possible Applications

**real_weather** was designed to provide more than just visual weather effects. Its configurable weather modes, automatic forecasts, map properties, and public Lua API allow developers to create dynamic environments and weather-dependent gameplay mechanics.

Some possible applications include:

- **Seasonal cycles:** Simulate spring, summer, autumn, and winter by changing AUTO presets throughout the year, with different weather probabilities and precipitation intensities for each season.

- **Regional climates:** Create deserts with frequent sandstorms, snowy mountains, tropical regions with heavy rainfall, or forests with persistent fog.

- **Dynamic world environments:** Allow different regions of the server to experience independent weather patterns or share synchronized forecasts.

- **Seasonal and holiday events:** Configure special weather conditions for Halloween, Christmas, anniversaries, and other important dates.

- **Weather-dependent encounters:** Change enemy appearances, encounter rates, difficulty, or available rewards depending on the current weather.

- **Environmental mechanics:** Create areas where weather affects accessibility, movement, hazards, or interactions with the environment.

- **Weather-dependent quests:** Create missions, puzzles, and special events that become available only under specific weather conditions.

- **Rare environmental phenomena:** Configure low-probability events involving eclipses, Blood Moons, thunderstorms, and other unusual weather combinations.

- **Weather forecasting services:** Create NPCs, weather stations, or interfaces that inform players about upcoming weather

## Installation

Place the Lua files in the following server directories:

```text
scripts/
└── real_weather/
    ├── main.lua
    ├── auto_config.lua
    ├── effects/
    │   └── visuals.lua
    └── data/
```

Place the corresponding visual assets under `assets/real_weather/`, keeping the directory and file names expected by `visuals.lua`. The `data/` directory must exist and be writable for AUTO forecast persistence. Generated `auto_forecast.dat` files and their backups are runtime data; a new installation does not require pre-generated forecasts.

Load the main module through the server's script loader, or from a server script:

```lua
local real_weather = require("scripts/real_weather/main")
```

The module initializes configured areas and registers its update handlers automatically. Loading the same module again in the same Lua environment reuses its initialized instance.

Configure the desired weather mode through each map's Custom Properties. JSON and asynchronous HTTP support are needed only for SYNC; the logger and Real Daytime integrations are optional.

## Map Custom Properties

The system uses the following custom map properties:

```text
Weather_mode
Weather_latitude (only for sync mode)
Weather_longitude (only for sync mode)
Weather_condition (generated by SYNC and AUTO, mandatory for CUS)
Weather_intensity (generated by SYNC and AUTO, optional for CUS)
Weather_secondary_effects (generated by SYNC and AUTO, optional for CUS)
Weather_autopreset (required for preset-based AUTO forecasts)
```

Some properties are configured manually, while others are automatically updated by **real_weather**, depending on the selected mode.

### Property ownership by mode

| Property | SYNC | CUS | AUTO | OFF |
| --- | --- | --- | --- | --- |
| `Weather_mode` | Configure | Configure | Configure | Configure |
| `Weather_latitude` / `Weather_longitude` | Required | Not used | Not used | Preserved |
| `Weather_condition` | Published | Configure | Published | Cleared |
| `Weather_intensity` | Published | Configure (optional) | Published | Cleared |
| `Weather_secondary_effects` | Published | Configure (optional) | Published | Cleared |
| `Weather_autopreset` | Not used | Not used | Required for a preset | Preserved |

An unconfigured map receives no active weather state or weather visuals. If a previously managed area loses its valid weather mode, the logical state and weather sprites are removed, but stored weather properties are not automatically cleared. Invalid SYNC coordinates or a missing JSON dependency cause the system to clear the weather state and attempt to clear the three weather-state properties. If the area properties cannot be read, the system preserves its last known logical state and retries through its normal update cycle.

### Weather_mode

Type:

```text
String
```

This property determines how the weather system behaves in the area.

Possible values:

```text
sync
cus
auto
off
```

**FOR THE REAL WEATHER SYSTEM TO WORK, THIS PROPERTY MUST BE SET TO SYNC, CUS, AUTO, OR OFF.**

**IF Weather_mode DOES NOT EXIST OR CONTAINS AN INVALID VALUE, THE AREA WILL NOT HAVE A VALID ACTIVE WEATHER MODE.**

### sync

Uses real-world weather information from the Open-Meteo API.

Example:

```text
Weather_mode = sync
Weather_latitude = -8.0476
Weather_longitude = -34.8770
```

The latitude and longitude determine which geographical location is used.

The system retrieves the current weather condition and automatically updates:

```text
Weather_condition
Weather_intensity
Weather_secondary_effects
```

For example, if the selected location is experiencing moderate rain, the area may receive:

```text
Weather_condition = rain
Weather_intensity = medium
Weather_secondary_effects =
```

If the API reports a thunderstorm or a thunderstorm with hail, the effective state and the published secondary-effects property include `lightning`.

The script accepts these WMO codes for storm conditions:

| Code | Weather condition | Intensity | Mandatory effect |
| --- | --- | --- | --- |
| 95 | `thunderstorm` | `low` | `lightning` |
| 96 | `hailstorm` | `low` | `lightning` |
| 97 | `thunderstorm` | `low` | `lightning` |
| 99 | `hailstorm` | `low` | `lightning` |

Codes 96 and 99 also set `has_hail = true` in the Lua state. All four mappings use a single intensity by design. The availability of hail-related codes depends on the meteorological model and API response. These codes are modeled weather information, not direct observations of individual hailstones or lightning strikes.

The weather is periodically synchronized with Open-Meteo.

The system uses a shared cache to avoid unnecessary requests.

If several maps use the same normalized coordinates, they can reuse the same meteorological observation.

If the API becomes temporarily unavailable, the last valid cached weather can remain available until a new observation is received.

**Note:** SYNC requires the JSON library, asynchronous HTTP support, and an internet connection, if no valid observation is available for the configured location, inherited weather-state properties are cleared. If JSON is unavailable, SYNC is disabled for the area and the missing dependency is reported, see [Optional Dependencies](#optional-dependencies) for installation details.

### cus

Uses a custom weather condition defined directly in the map properties.

Example:

```text
Weather_mode = cus
Weather_condition = rain
Weather_intensity = high
```

This produces a map configured for heavy rain.

Another example:

```text
Weather_mode = cus
Weather_condition = snow
Weather_intensity = medium
```

This configures medium-intensity snow.

CUS mode does not require an internet connection or access to Open-Meteo.

The weather remains under the control of the map's custom properties.

Optional secondary effects can be specified as a comma-separated list:

```text
Weather_mode = cus
Weather_condition = rain
Weather_intensity = high
Weather_secondary_effects = lightning, blood_moon
```

Mandatory effects are added to the effective state automatically. CUS does not rewrite the manually configured weather-state properties; use `get_state()` to obtain the normalized intensity and complete effective secondary-effect list.

### auto

Automatically generates weather conditions using a configured preset.

Example:

```text
Weather_mode = auto
Weather_autopreset = auto_preset1
```

The selected preset determines:

- which weather conditions can occur;
- the probability of each condition;
- which intensities are allowed;
- which optional secondary effects can occur and their probabilities;
- how many weather entries are maintained, including the current weather;
- when the forecast advances to its next entry.

Unlike SYNC, AUTO does not use real-world weather information.

Instead, it creates a weather forecast using weighted random selection.

The forecast is shared between maps using the same preset. Global special dates can override the current AUTO weather without replacing the underlying forecast queue. Missing or invalid presets fall back to clear weather with low intensity, subject to special-date overrides.

### off

Disables weather management for the area and clears its weather-state properties.

Example:

```text
Weather_mode = off
```

When OFF is enabled, the system clears its active weather state, attempts to clear `Weather_condition`, `Weather_intensity`, and `Weather_secondary_effects`, and notifies the visual module to remove the area's weather effects. Coordinates and preset selection are preserved for later use. OFF does not delete the shared AUTO forecast.

## Weather_latitude

Type:

```text
Float
```

This property is used only when:

```text
Weather_mode = sync
```

It represents the geographical latitude used by Open-Meteo.

Accepted range:

```text
-90 to +90
```

Example:

```text
Weather_latitude = -8.0476
```

## Weather_longitude

Type:

```text
Float
```

This property is used only when:

```text
Weather_mode = sync
```

It represents the geographical longitude.

Accepted range:

```text
-180 to +180
```

Example:

```text
Weather_longitude = -34.8770
```

Both coordinates must be valid for SYNC mode to function.

## Weather_condition

Type:

```text
String
```

This property represents the current weather condition.

Supported values:

```text
clear
clouds
fog
rain
snow
snow_grains
thunderstorm
hailstorm
hail
sandstorm
sunny
```

When using SYNC or AUTO, this property is automatically updated by **real_weather**.

When using CUS, it must be configured manually.

Example:

```text
Weather_condition = thunderstorm
```

Another script can read it using:

```lua
local weather = Net.get_area_custom_property(area_id, "Weather_condition")
```

This allows other systems to read the stored weather condition. For the normalized active weather state, use `real_weather.get_state(area_id)`.

Example:

```lua
if weather == "rain" then
  -- activate a rain-related event
end
```

**Note:** `hail`, `sandstorm`, and `sunny` are available in CUS and AUTO, but are not directly mapped from Open-Meteo by this script. `hailstorm` is a separate primary condition supported by all three active modes. Only `clear` has no primary sprite.

## Supported Weather Conditions

The system currently supports eleven weather conditions. Only `rain` and `snow` have three selectable intensities; the other conditions use `low` as their logical intensity. The fixed intensity does not imply that a storm is visually weak.

| Weather condition | SYNC | CUS | AUTO | Intensities | Mandatory secondary effect |
| --- | --- | --- | --- | --- | --- |
| `clear` | Yes | Yes | Yes | `low` | — |
| `clouds` | Yes | Yes | Yes | `low` | — |
| `fog` | Yes | Yes | Yes | `low` | — |
| `rain` | Yes | Yes | Yes | `low`, `medium`, `high` | — |
| `snow` | Yes | Yes | Yes | `low`, `medium`, `high` | — |
| `snow_grains` | Yes | Yes | Yes | `low` | — |
| `hail` | No | Yes | Yes | `low` | — |
| `thunderstorm` | Yes | Yes | Yes | `low` | `lightning` |
| `hailstorm` | Yes | Yes | Yes | `low` | `lightning` |
| `sandstorm` | No | Yes | Yes | `low` | — |
| `sunny` | No | Yes | Yes | `low` | — |

The examples below use CUS mode so that each condition can be reproduced without waiting for a real-world weather event or an AUTO roll.

<!-- Preview images are documentation-only. Add the GIF files under docs/gifs/ and uncomment the corresponding Markdown image links. -->


### Clear weather (`clear`)

Removes the primary weather sprite. It is a valid active weather condition, unlike Weather mode OFF.

Example:

```text
Weather_mode = cus
Weather_condition = clear
Weather_intensity = low
```

![Clear weather preview](docs/gifs/clear.gif) 

### Clouds (`clouds`)

Displays a subtle darkening filter over the map. It uses a single intensity.

Example:

```text
Weather_mode = cus
Weather_condition = clouds
Weather_intensity = low
```

![Clouds preview](docs/gifs/clouds.gif)

### Fog (`fog`)

Displays an animated fog effect. It can be used for misty environments, low-visibility areas, and weather-based events.

Example:

```text
Weather_mode = cus
Weather_condition = fog
Weather_intensity = low
```

![Fog preview](docs/gifs/fog.gif) 

### Rain (`rain`)

Displays animated rainfall. Light, moderate, and heavy rain are selectable through `Weather_intensity`.
Example:

```text
Weather_mode = cus
Weather_condition = rain
Weather_intensity = medium
```

| Low | Medium | High |
| --- | --- | --- |
| ![Light rain](docs/gifs/rain_low.gif) | ![Moderate rain](docs/gifs/rain_medium.gif) | ![Heavy rain](docs/gifs/rain_high.gif) |

### Snow (`snow`)

Displays animated snowfall. It supports light, moderate, and heavy snow.

Example:

```text
Weather_mode = cus
Weather_condition = snow
Weather_intensity = medium
```

| Low | Medium | High |
| --- | --- | --- |
| ![Light snow](docs/gifs/snow_low.gif) | ![Moderate snow](docs/gifs/snow_medium.gif) | ![Heavy snow](docs/gifs/snow_high.gif) |

### Snow Grains (`snow_grains`)

Displays slowly falling snowflakes, creating a more delicate and visually distinctive snowfall effect.

Example:

```text
Weather_mode = cus
Weather_condition = snow_grains
Weather_intensity = low
```

![Snow Grains preview](docs/gifs/snow_grains.gif)

### Hail (`hail`)

Displays the dedicated hail effect without requiring rain or lightning. It is a primary condition available in CUS and AUTO.

Example:

```text
Weather_mode = cus
Weather_condition = hail
Weather_intensity = low
```

![Hail preview](docs/gifs/hail.gif)

### Thunderstorm (`thunderstorm`)

Displays animated rainfall with a subtle darkening filter over the map. The `lightning` secondary effect is always included. It uses a single intensity.

Example:

```text
Weather_mode = cus
Weather_condition = thunderstorm
Weather_intensity = low
```

![Thunderstorm preview](docs/gifs/thunderstorm.gif)

### Hailstorm (`hailstorm`)

Displays animated rain and hail together with a subtle darkening filter over the map. Like `thunderstorm`, it always includes the `lightning` secondary effect and uses a single intensity.

Example:

```text
Weather_mode = cus
Weather_condition = hailstorm
Weather_intensity = low
```

![Hailstorm preview](docs/gifs/hailstorm.gif)

### Sandstorm (`sandstorm`)

Displays an animated sandstorm effect. It is available in CUS and AUTO.

Example:

```text
Weather_mode = cus
Weather_condition = sandstorm
Weather_intensity = low
```

![Sandstorm preview](docs/gifs/sandstorm.gif)

### Sunny (`sunny`)

Displays a dedicated sunlight effect during the daytime period only. The logical condition remains `sunny` at night, even though its primary sprite is hidden. It is available in CUS and AUTO.

Example:

```text
Weather_mode = cus
Weather_condition = sunny
Weather_intensity = low
```

![Sunny preview](docs/gifs/sunny.gif)

**Note:** Sunny follows the server's local daytime period by default. When valid Real Daytime properties are available, it follows the area's configured day and night cycle, see [Real Daytime Compatibility](#real-daytime-compatibility).

## Weather_intensity

Type:

```text
String
```

This property represents the intensity of the current weather.

Possible values:

```text
low
medium
high
```

Example:

```text
Weather_intensity = high
```

Only `rain` and `snow` support variable intensities. All other weather conditions use `low` as their effective logical intensity,
See [Supported Weather Conditions](#supported-weather-conditions) for the complete intensity reference. 

In SYNC mode, the intensity is determined by the received meteorological code.

In AUTO mode, it is selected according to the preset.

In CUS mode, it is configured manually. Missing or invalid values default to `low`, and fixed-intensity conditions always use `low` in the effective state. The original CUS property is not rewritten.

Another script can read the intensity using:

```lua
local intensity = Net.get_area_custom_property(area_id, "Weather_intensity")
```

This reads the stored intensity property. To obtain the effective intensity after normalization, use `real_weather.get_state(area_id)`.

## Weather_secondary_effects

Type: `String` (comma-separated effect names).

Supported values:

| Effect | Behavior | Visual period |
| --- | --- | --- |
| `lightning` | Brief flashes at randomized intervals | Any |
| `eclipse` | Persistent eclipse filter | Day |
| `blood_moon` | Persistent red filter | Night |

An empty value means no explicitly selected secondary effects. Multiple effects can coexist with the primary weather.

Example:

```text
Weather_mode = cus
Weather_condition = rain
Weather_intensity = medium
Weather_secondary_effects = lightning, eclipse, blood_moon
```

The eclipse and Blood Moon remain selected, but only render during their allowed periods. Their selection does not force a change of the main weather condition.

**Note:** Eclipse and Blood Moon follow the visual time periods described in [Visual Time Periods](#visual-time-periods) and support optional [Real Daytime Compatibility](#real-daytime-compatibility).

### Mandatory secondary effects

`thunderstorm` and `hailstorm` always include `lightning` in SYNC, CUS, and AUTO. Mandatory effects are defined in `visuals.lua`, combined with selected effects, deduplicated, and included in the effective state.

SYNC and AUTO publish the complete effective list as a comma-separated string. CUS reads manual selections and adds mandatory effects internally without rewriting the map property. OFF clears the published list. Switching to SYNC or AUTO replaces inherited selections with the effective list of the new mode.

To read the effective list in any active mode:

```lua
local state = real_weather.get_state(area_id)

if state then
  for _, name in ipairs(state.secondary_effects or {}) do
    print(name)
  end
end
```

The state list represents selected effects, not a guarantee that the associated sprite is currently visible.

### Supported Secondary Effects

Secondary effects can coexist with any primary weather condition, including `clear`.

#### Lightning (`lightning`)

Displays brief electrical flashes at randomized intervals.

The configured flash duration is 0.033 seconds, with intervals randomly selected between 5 and 15 seconds. These intervals are shared by players within the same area.

Lightning is mandatory for `thunderstorm` and `hailstorm`, but can also be selected for other conditions in CUS and AUTO.

Example:

```text
Weather_mode = cus
Weather_condition = rain
Weather_intensity = high
Weather_secondary_effects = lightning
```

The preview below demonstrates lightning during a thunderstorm.

![Lightning preview during a thunderstorm](docs/gifs/thunderstorm.gif)

#### Eclipse (`eclipse`)

Displays a persistent eclipse filter during the daytime period.

Example:

```text
Weather_mode = cus
Weather_condition = clear
Weather_secondary_effects = eclipse
```
![Eclipse preview](docs/gifs/eclipse.gif)

#### Blood Moon (`blood_moon`)

Displays a persistent red filter during the nighttime period.

The visual module selects one of two textures depending on the area's Real Daytime configuration.

Example:

```text
Weather_mode = cus
Weather_condition = fog
Weather_secondary_effects = blood_moon
```

![Blood Moon with Real Daytime](docs/gifs/blood_moon.gif)

See [Blood Moon Alternative Texture](#blood-moon-alternative-texture) for more information.

## Weather_autopreset

Type:

```text
String
```

This property is used when:

```text
Weather_mode = auto
```

It determines which automatic weather preset is used by the map, the preset selection is preserved when switching to another weather mode. Previously saved preset selections can also be restored when an area is initialized, even if AUTO is not currently active.

Example:

```text
Weather_autopreset = auto_preset1
```

Default presets are configured in `scripts/real_weather/auto_config.lua`, inside the returned `presets` table. At runtime they are available through `real_weather.auto_config`.

The script currently includes two example presets:

```text
auto_preset1
auto_preset2
```

Additional presets can be created.

### auto_preset1

The first default preset uses clear weather and rain.

Configuration:

```lua
auto_preset1 = {
  forecast = 7,

  times = { "00:00" },

  conditions = {
    { name = "clear", chance = 50 },

    {
      name = "rain",
      chance = 16.67,
      intensities = { "low" },
      secondary_effects = { { name = "lightning", chance = 10 } }
    },

    {
      name = "rain",
      chance = 16.67,
      intensities = { "medium" },
      secondary_effects = { { name = "lightning", chance = 10 } }
    },

    {
      name = "rain",
      chance = 16.66,
      intensities = { "high" },
      secondary_effects = { { name = "lightning", chance = 10 } }
    }
  }
}
```

This preset:

- maintains seven weather entries, including the current weather;
- advances the forecast at midnight;
- gives clear weather a total weight of 50;
- gives rain a combined weight of 50;
- supports three different rain intensities;
- gives each generated rain entry a 10% chance of including lightning (5% across all generated entries before special-date overrides).

### auto_preset2

The second default preset uses clear weather and snow.

Configuration:

```lua
auto_preset2 = {
  forecast = 4,

  times = { "06:00", "18:00" },

  conditions = {
    { name = "clear", chance = 50 },

    {
      name = "snow",
      chance = 16.67,
      intensities = { "low" }
    },

    {
      name = "snow",
      chance = 16.67,
      intensities = { "medium" }
    },

    {
      name = "snow",
      chance = 16.66,
      intensities = { "high" }
    }
  }
}
```

This preset:

- maintains four weather entries;
- advances the forecast at 06:00 and 18:00;
- generates clear weather or snow;
- supports low, medium, and high snow intensity.

## Creating Custom AUTO Presets

You can create additional presets in the `presets` table of `scripts/real_weather/auto_config.lua`, presets can also be created or modified at runtime through the public Lua API.

For example:

```lua
auto_preset3 = {
  forecast = 5,

  times = {
    "06:00",
    "12:00",
    "18:00"
  },

  conditions = {
    { name = "clear", chance = 50 },
    { name = "clouds", chance = 30 },

    {
      name = "rain",
      chance = 20,
      intensities = { "low", "medium" }
    }
  }
}
```

Then configure a map using:

```text
Weather_mode = auto
Weather_autopreset = auto_preset3
```

The map will use this forecast configuration.

### Creating Presets at Runtime

Other server scripts can create or modify AUTO presets without restarting the server.

Example:

```lua
local real_weather = require("scripts/real_weather/main")

real_weather.auto_config.auto_preset3 = {
  forecast = 5,
  times = { "06:00", "12:00", "18:00" },

  conditions = {
    { name = "clear", chance = 50 },
    { name = "clouds", chance = 30 },
    {
      name = "rain",
      chance = 20,
      intensities = { "low", "medium" }
    }
  }
}

real_weather.refresh_preset("auto_preset3")
```

The `refresh_preset()` function applies the updated configuration to matching areas and attempts to persist the preset, use lowercase preset names to ensure compatibility with the normalized preset lookup.

See [Saving a Preset](#saving-a-preset) for more information about persistence.

### Understanding Forecast

The `forecast` value determines how many weather entries are stored in advance.

Example:

```lua
forecast = 5
```

This creates a queue containing the current weather and four future conditions.

The supported range is:

```text
1 to 256
```
If `forecast` is omitted, the default value is 1.

### Understanding Times

The `times` table determines when the AUTO forecast advances.

Example:

```lua
times = { "06:00", "12:00","18:00" }
```

This schedules three weather forecast transitions per day.

All times use the local time of the computer running the server.

Times must use the `HH:MM` format. Duplicate times are automatically removed, and the schedule is sorted chronologically.

AUTO scheduling is independent of Real Daytime and its timezone settings.

### Understanding Chances

The `chance` value determines the relative probability of a weather condition.

Example:

```lua
conditions = {
  { name = "clear", chance = 70 },

  {
    name = "rain",
    chance = 30,
    intensities = { "low", "medium" }
  }
}
```

This gives clear weather approximately a 70% chance and rain approximately a 30% chance for each newly generated weather entry.

**PRIMARY WEATHER CHANCE VALUES DO NOT NEED TO ADD UP TO 100.**

The system calculates probabilities using relative weights. Each condition weight must be positive and finite. Variable-intensity conditions require a non-empty list of valid intensities. Fixed-intensity conditions can omit `intensities`; their effective and saved preset intensity is normalized to `low`.

Primary weather conditions cannot have a chance value of zero. To disable a condition, remove its entry from the preset, optional secondary effects follow different probability rules and accept chance values from 0 to 100.

### Understanding Secondary Effect Chances

Optional secondary effects can be added to each condition entry:

```lua
{
  name = "rain",
  chance = 30,
  intensities = { "low", "medium", "high" },
  secondary_effects = {
    { name = "lightning", chance = 20 },
    { name = "blood_moon", chance = 5 }
  }
}
```

Unlike the relative weights used for primary conditions, secondary-effect chances are independent percentages from 0 to 100, evaluated only after that condition entry is selected. A chance of 100 always selects the effect; a chance of 0 never selects it. Valid intensities are selected uniformly from the listed options. Mandatory effects do not require a chance entry and cannot be disabled by assigning a chance of 0.

Selected optional effects are stored with each generated forecast entry. Period restrictions are evaluated by the visual module, not by the random weather generator.

### Forecast Preservation

- AUTO forecasts are not regenerated whenever the server updates a map.

- When the forecast advances, existing future entries move forward and new entries are generated to maintain the configured forecast length.

- Changing a preset's conditions, probabilities, intensities, or secondary-effect probabilities does not automatically reroll existing entries.

- Changing the forecast length resizes the existing queue, preserving entries whenever possible.

- Changing the schedule preserves the existing forecast entries while updating their scheduled positions.

- A complete forecast reset can be requested through `real_weather.reset_preset_forecast()`.

- If the system clock moves back to an earlier forecast slot, the affected forecast queue is regenerated.

## AUTO Special Dates

Configure special dates in the `fixed_dates` table of `scripts/real_weather/auto_config.lua`. At runtime the table is exposed as `real_weather.auto_fixed_dates`.

The included examples are:

```lua
fixed_dates = {
    -- Christmas: every year
    ["12-25"] = { condition = "snow_grains", intensity = "low" },

    -- Halloween: every year
    ["10-31"] = { condition = "fog", intensity = "low", secondary_effects = { "blood_moon" } },
}
```

- `MM-DD` repeats every year.
- `YYYY-MM-DD` applies to a specific date and has priority over a matching annual date.

For example, to configure a specific date with a selected secondary effect:

```lua
["2027-10-31"] = {
  condition = "fog",
  intensity = "low",
  secondary_effects = { "blood_moon" }
}
```

- Special dates apply globally to all AUTO areas, regardless of the selected preset, including areas with missing or invalid presets, they use the server's local calendar, independently of Real Daytime and its timezone settings.

- Special dates override the current weather condition, intensity, and secondary effects without modifying the underlying shared forecast queue.

- Unlike AUTO preset conditions, special dates use a simple list of secondary-effect names without probability values. Randomly selected effects are not inherited from the underlying forecast, while mandatory effects are still included automatically. Visual time restrictions continue to apply.

- When the special date ends, the system resumes the weather and secondary effects of the currently scheduled forecast entry.

- The current forecast entry reflects today's special date, while future entries use the dates of their scheduled slots.

- A date change can therefore alter the effective weather even between scheduled forecast transitions.

- SYNC, CUS, and OFF are not affected.

- Runtime changes to `auto_fixed_dates` are not saved by the AUTO persistence system.

## Shared AUTO Forecasts

Maps using the same preset share one forecast queue.

Example:

```text
Area A
Weather_mode = auto
Weather_autopreset = auto_preset1
```

```text
Area B
Weather_mode = auto
Weather_autopreset = auto_preset1
```

Both maps use the same generated weather sequence.

However:

```text
Area C
Weather_mode = auto
Weather_autopreset = auto_preset2
```

Area C uses a different forecast.

This is useful for servers containing regions that should share the same climate while other regions have independent weather patterns.

## Using real_weather for Server Events

One of the main purposes of **real_weather** is to provide weather information that other server scripts can use.

Instead of independently calculating weather conditions, other scripts can simply read:

```text
Weather_condition
Weather_intensity
Weather_secondary_effects
```

These properties make it possible to create content that depends on the current environment. For gameplay that must use normalized CUS settings, mandatory effects, or distinguish an active climate from an invalid or disabled area, use `real_weather.get_state(area_id)` instead of relying only on stored map properties.

## Events Based on Weather Conditions

A script can check the current weather to activate an event.

Example:

```lua
local real_weather = require("scripts/real_weather/main")
local state = real_weather.get_state(area_id)

if state and state.condition == "rain" then
  -- activate a rain event
end
```

Possible uses include:

- special encounters during rain;
- stronger enemies during thunderstorms;
- environmental changes during snowfall;
- different music based on the weather;
- weather-dependent quests;
- special rewards during rare conditions;
- weather-related visual effects;
- different gameplay mechanics depending on the climate.

Example:

```lua
if state and state.condition == "thunderstorm" then
  -- activate a thunderstorm event
end
```

## Events Based on Weather Intensity

Another script can check the intensity of the current condition.

Example:

```lua
local real_weather = require("scripts/real_weather/main")
local state = real_weather.get_state(area_id)

if state and state.intensity == "high" then
  -- activate an intense-weather event
end
```

This allows the server to distinguish between different levels of precipitation or other weather effects.

## Combining Weather and Intensity

Weather conditions and intensities can also be combined.

For example, an event could occur only during heavy rain.

```lua
local real_weather = require("scripts/real_weather/main")
local state = real_weather.get_state(area_id)

if state
    and state.condition == "rain"
    and state.intensity == "high" then
  -- activate a heavy-rain event
end
```

Another example:

```lua
if state
    and state.condition == "snow"
    and state.intensity == "medium" then
  -- activate a snowfall event
end
```

This makes it possible to create more specific environmental interactions.

## Events Based on Secondary Effects

To react to a secondary effect, use the effective state rather than comparing the entire comma-separated property:

```lua
local real_weather = require("scripts/real_weather/main")
local state = real_weather.get_state(area_id)

if state then
  for _, name in ipairs(state.secondary_effects or {}) do
    if name == "blood_moon" then
      -- activate Blood Moon-related gameplay
      break
    end
  end
end
```

This example detects whether Blood Moon is selected in the logical weather state, including during periods when its visual effect is not visible, events that must occur exclusively during the nighttime period require an additional time check.

## Getting Weather Information Through the API

In addition to map properties, **real_weather** provides a public Lua API.

You can access the module using:

```lua
local real_weather = require(
  "scripts/real_weather/main"
)
```

### Getting the Current Weather

```lua
local state = real_weather.get_state(area_id)

if state then
  print(state.condition)
  print(state.intensity)
end
```

The state is an independent copy, or `nil` when no active weather is available. Active states include `mode`, `condition`, `intensity`, and `secondary_effects` (an array of effective effect names).

AUTO states also expose `autopreset`, `auto_slot` (when a queue is available), and `fixed_date` when a special date applies.

In SYNC mode, the state may also contain:

```text
temperature
wind_speed
wind_direction
cloud_cover
visibility
observed_at
code
has_hail
location_key
```

These values can be used by other server systems. Temperature is in degrees Celsius, wind speed in km/h, wind direction in degrees, cloud cover in percent, and visibility in meters when supplied. `observed_at` is the observation time returned by the API; SYNC requests use UTC.

### Getting the Current Mode

```lua
local mode, reason = real_weather.get_mode(area_id)
```

A valid mode is returned as a string. If the property lookup fails, the function returns `nil, "property_read_failed"`. A missing or invalid mode returns `nil`.

### Changing the Weather Mode

```lua
real_weather.set_mode(area_id, "cus")
```

This updates the map's weather mode and immediately refreshes the area. The function returns a success flag and a result or error reason. Configure required coordinates, preset, or CUS condition as appropriate; a failed refresh does not roll back the mode property.

### Refreshing a Map

```lua
real_weather.refresh_area(area_id)
```

To request a forced refresh attempt:

```lua
real_weather.refresh_area(area_id, true)
```

- Forced SYNC refreshes bypass the normal cache freshness interval but still respect pending requests, retry intervals, and safety cooldowns.

- A successful refresh may mean a request was started, is already pending, or a cached observation was reused. It does not necessarily mean a new HTTP response has arrived.

- In AUTO mode, forcing a refresh does not reset or reroll the existing forecast.

### Refreshing All Maps

```lua
real_weather.refresh_all()
```

To request a forced SYNC refresh for all areas:

```lua
real_weather.refresh_all(true)
```

Forced updates still respect shared location caching, pending requests, retry intervals, and safety cooldowns, this function does not return an aggregated success or failure report.

### Reading an AUTO Forecast

```lua
local result = real_weather.get_forecast(area_id)

if result then
  for _, entry in ipairs(result.forecast) do
    print(
      entry.time,
      entry.condition,
      entry.intensity
    )
  end
end
```

The result contains `preset` and `forecast`. Each entry includes `time` (`YYYY-MM-DD@HH:MM`, server-local time), `condition`, `intensity`, `secondary_effects`, and `fixed_date` when applicable. The function refreshes the area before reading the queue and returns `nil, reason` when the forecast is unavailable.

A valid AUTO preset is required to retrieve a forecast. An area may still have active fallback weather or special-date weather even when no valid forecast is available.

### Saving a Preset

After modifying an AUTO preset:

```lua
real_weather.save_preset("auto_preset1")
```

This saves the configuration without regenerating the existing forecast. The third return value indicates whether persistence has completed. For example:

```lua
local ok, reason, saved = real_weather.save_preset("auto_preset1")

if ok and not saved then
  -- changes are pending a persistence retry
end
```

To apply updated preset settings to matching areas:

```lua
real_weather.refresh_preset("auto_preset1")
```

To discard the existing forecast and generate a new one when the preset is used:

```lua
real_weather.reset_preset_forecast("auto_preset1")
```

### Inspecting Supported Conditions and Secondary Effects

```lua
local conditions = real_weather.get_supported_conditions()
local secondary = real_weather.effects.get_supported_secondary_effects()
local mandatory = real_weather.effects.get_mandatory_secondary_effects("thunderstorm")
```

These functions return independent lists of supported condition names, secondary-effect names, and mandatory effects for a condition.

### Checking Property Publication

```lua
local status = real_weather.get_property_write_status(area_id)
```

`true` means the last tracked publication succeeded, `false` means a property write failed, and `nil` means no publication status is recorded. CUS does not publish normalized weather properties. This status does not confirm that the client rendered the corresponding sprites.

### Refreshing Visuals

```lua
local success = real_weather.effects.refresh_area(area_id)
```

Refreshes the area's visual effects using its current visual state without requesting new weather information, for asset validation, see [Asset Validation and Recovery](#asset-validation-and-recovery).

### Public API Reference

| Function | Returns / behavior |
| --- | --- |
| `get_mode(area_id)` | Valid configured mode or `nil`; `property_read_failed` as a second return on read failure |
| `set_mode(area_id, mode)` | Success flag, result/reason; refreshes area |
| `get_state(area_id)` | Independent state or `nil` |
| `get_property_write_status(area_id)` | Last tracked publication status or `nil` |
| `refresh_area(area_id, force)` | Success flag, result/reason |
| `refresh_all(force)` | Refreshes configured areas; no result value |
| `get_forecast(area_id)` | Forecast result or `nil, reason` |
| `save_preset(name)` | `true, nil, saved_to_disk` or `false, reason` |
| `refresh_preset(name)` | Success, updated count, failed count; validation error if applicable |
| `reset_preset_forecast(name)` | Success, updated count, failed count; validation error if applicable |
| `get_supported_conditions()` | Independent list of supported conditions |
| `on_change(callback)` | Unsubscribe function |

All calls in this table are on the `real_weather` module. `refresh_preset()` and `reset_preset_forecast()` also attempt to save changes, but their success flags describe area updates, not confirmed disk persistence. Both identify affected areas before changing the queue. If the area list or properties cannot be read, they return `false, 0, 0, reason` without discarding the existing queue. A later failure while updating individual areas may still result in a partial update.

A property publication status describes the last tracked write, not the outcome of a subsequent failed read. `refresh_area()` returns `false, "property_read_failed"` when the bulk custom-property query fails.

## Weather Change Notifications

The system also allows other scripts to register callbacks when weather conditions change.

Example:

```lua
local unsubscribe = real_weather.on_change(
  function(area_id, state, previous)

    if state then
      print(
        "Weather:",
        area_id,
        state.condition,
        state.intensity
      )
    else
      print("Weather removed:", area_id)
    end

  end
)
```

Callbacks receive the area identifier, the new state, and the previous state as independent copies. Changes to secondary effects, mode, AUTO slot, special date, or SYNC observation metadata can also trigger callbacks. A visual-only period or texture transition does not necessarily change the logical weather state.

The registration function returns another function that can be called to stop receiving notifications.

This allows external systems to react immediately when the weather changes instead of constantly checking the map properties.

## Weather Forecast Persistence

AUTO weather forecasts are automatically saved to:

```text
scripts/real_weather/data/auto_forecast.dat
```

The system uses a custom data format that does not require JSON.

Saved information includes:

- generated weather forecasts;
- schedule positions;
- preset configurations explicitly saved through the public API;
- map preset selection changes detected during runtime;
- file version and revision information.

This allows weather forecasts to survive server restarts.

For example, if tomorrow's forecast is already set to heavy rain, restarting the server should not generate a different forecast merely because it restarted, provided the saved forecast remains valid and its schedule is still applicable.

### Backup Recovery

Real Weather also manages temporary files and backups:

```text
auto_forecast.dat
auto_forecast.dat.tmp
auto_forecast.dat.tmp.new
auto_forecast.dat.bak
auto_forecast.dat.bak.old
```

If the main forecast file is corrupted or an interrupted save leaves a newer valid snapshot, the system attempts to recover the most recent valid forecast.

If no valid saved forecast is available, new forecasts are generated as necessary.

The `scripts/real_weather/data/` directory must exist and be writable. Failed saves are retried after 30 seconds. Persisted preset overrides take precedence over the corresponding defaults in `auto_config.lua` when the module loads.
## Automatic Weather Updates

Real Weather manages its updates automatically.

Default settings:

```lua
local FETCH_INTERVAL = 600
local RETRY_INTERVAL = 120
local REQUEST_TIMEOUT = 90
local FORCE_COOLDOWN = 30
local AREA_SCAN_INTERVAL = 30
```

These values represent seconds.

The system automatically:

- scans map configurations every 30 seconds;
- checks AUTO schedules and special dates at least once per minute under normal server operation;
- requests updated SYNC weather when necessary;
- notifies registered listeners when the logical weather state changes;
- saves pending forecast changes and retries failed saves;
- removes unused location cache entries when cleanup is enabled.

## Weather Cache

The system includes an optional automatic cleanup mechanism for unused location cache entries.

Configuration:

```lua
local real_weather = require("scripts/real_weather/main")

real_weather.cache_cleanup = {
  enabled = true,
  unused_after = 1800
}
```

By default, location cache entries that have not been used for 30 minutes are eligible for removal. This is an unused-cache cleanup timeout, not a maximum observation age. A location still in use can retain its last successful observation during an extended API outage.

To disable location cache expiration:

```lua
real_weather.cache_cleanup.enabled = false
```

The system still cleans up weather states belonging to removed areas.

## Visual Weather Effects

Real Weather uses a separate visual effects module:

```text
scripts/real_weather/effects/visuals.lua
```

The main module determines the logical weather state and notifies the visual module when it changes. The visual module manages sprites for connected players, including player joins, area transfers, disconnects, failed operations, and time-dependent rendering.

Primary weather transitions do not automatically remove unchanged secondary effects.

The visual module reconciles the population of managed areas every 30 seconds to recover missed player synchronization events.

For visual descriptions and previews, see [Supported Weather Conditions](#supported-weather-conditions) and [Supported Secondary Effects](#supported-secondary-effects).

### Visual Time Periods

By default, periods use the local time of the server:

| Period | Time (inclusive) |
| --- | --- |
| Day | 06:01–18:00 |
| Night | 18:01–06:00 (crosses midnight) |

These periods affect `sunny`, `eclipse`, and `blood_moon`. AUTO forecast scheduling is independent of visual time restrictions.

## Real Daytime Compatibility

Real Weather optionally integrates with [Real Daytime](https://github.com/DarkwarePX/Real-time-day-for-ONB-servers), another project developed by Darkware.

The integration uses only area Custom Properties:

```text
Ambient_day_night
Day_time
```

No direct module import, file detection, shared global instance, or mandatory dependency is required. Integration is determined independently for each area.

When `Ambient_day_night` is `sync` or `cus` and `Day_time` contains a recognized phase, Real Weather uses the following visual periods:

| Real Daytime phase | Real Weather period |
| --- | --- |
| `dawn` | Night |
| `morning` | Day |
| `afternoon` | Day |
| `night` | Night |
| `day` | Day (also accepted) |

When Real Daytime is OFF, unconfigured, or does not publish a recognized phase, Real Weather falls back to the server's local time. It does not use Real Daytime's custom timezone in OFF mode. Correct configuration of these properties is the server administrator's responsibility.

### Blood Moon Alternative Texture

The `blood_moon` configuration contains an optional `alter_texture` field:

```lua
blood_moon = {
  type = "persistent",
  sprite_id = "real_weather:blood_moon",
  texture = "/server/assets/real_weather/blood_moon/blood_moon.png",
  alter_texture = "/server/assets/real_weather/blood_moon/blood_moon2.png",
  animation = "/server/assets/real_weather/blood_moon/blood_moon.animation",
  state = "BLOOD_MOON",
  period = "night"
}
```

| Area lighting | Texture | Purpose |
| --- | --- | --- |
| Real Daytime visual influence active (`sync` or `cus`, recognized phase) | `blood_moon.png` | Red filter designed to work with Real Daytime's lighting filters |
| Real Daytime OFF, unconfigured, absent, or invalid phase | `blood_moon2.png` | Self-contained luminous red filter for the nighttime period |

Both textures use the same animation definition and must have compatible frame layouts. Only the selected texture and its animation are required when allocating the sprite.

The selection is resolved per area and can change while the server is running. The two variants use different sprite identifiers (`real_weather:blood_moon` and `real_weather:blood_moon:alt`) to avoid client-side issues observed when reusing one identifier for different textures. Cleanup conflicts are checked before allocating either variant. The shared effect configuration remains unchanged, allowing different maps to render different textures simultaneously.

The existing visual update loop detects texture changes even when the active period does not change. No direct communication with Real Daytime is required.

## Asset Validation and Recovery

The visual module checks asset availability before sprite allocation. Missing files or failed sprite operations are logged, and failed synchronization or cleanup operations are retried. If a player-list query fails while the desired primary effect is inactive, the module attempts to remove known primary sprites using its tracked player records. It also removes known secondary sprites that are no longer selected or whose texture has changed. The remaining synchronization work is retried when the query becomes available. A missing alternative texture does not prevent the original Blood Moon texture from being used where it is applicable.

To inspect the configured assets manually:

```lua
local real_weather = require("scripts/real_weather/main")
local ok, missing = real_weather.effects.validate_assets()

if not ok then
  for _, path in ipairs(missing) do
    print("Missing weather asset: " .. path)
  end
end
```

## Known Visual Limitations

- The ONB client currently has an animation-loop issue. `visuals.lua` includes a temporary `animation_loop_workaround` that redraws primary sprites according to their configured loop durations. It can be disabled after native looping is fixed.
- Real Daytime foreground changes and Real Weather sprite changes are independent operations. Brief blending of old and new filters can occur during period transitions before the client settles. This is an observed synchronization limitation; the exact client-side cause has not been established. No artificial delay or direct dependency is introduced to hide it.
- Logical state and successfully published map properties do not guarantee visual rendering when assets are missing or client operations fail.

## Optional Dependencies

The system can use two optional Lua libraries. Real Daytime is also optional, as described in [Real Daytime Compatibility](#real-daytime-compatibility).

### JSON

Used to decode real-world weather responses in SYNC mode.

Expected path:

```text
scripts/libs/json.lua
```

Library:

https://github.com/rxi/json.lua

Without JSON, SYNC mode is unavailable, but AUTO and CUS can continue working.

### Logger

The shared logger can be integrated for error reporting, warnings, and status information.

Expected path:

```text
scripts/logger/logger.lua
```

When available, the module registers a logger named `real_weather` and uses its logging methods. The actual log destinations and any additional dependencies are determined by the installed logger. If the optional integration is unavailable or a logging method fails, the module falls back to ordinary console printing.

## Summary

**real_weather** provides one main weather configuration property:

```text
Weather_mode
```

Four operating modes:

```text
sync
cus
auto
off
```

Additional configuration properties:

```text
Weather_latitude
Weather_longitude
Weather_autopreset
```

Three weather-state properties:

```text
Weather_condition
Weather_intensity
Weather_secondary_effects
```

Together, these properties allow other scripts to create content based on:

- real-world weather conditions;
- manually configured weather;
- automatically generated climate forecasts;
- different weather intensities;
- scheduled weather changes;
- unique climates for different server regions.

The system also provides eleven primary weather conditions (ten animated effects and `clear`), three secondary effects, shared weather information, automatic updates, persistent forecasts, backup recovery, special-date overrides, mandatory and optional secondary effects, time-dependent visuals, and optional Real Daytime compatibility.

This makes **real_weather** useful not only as a visual weather system, but also as an environmental foundation for server events, encounters, quests, music, environmental interactions, and future weather management interfaces.

---

**real_weather v0.1 — Developed by Darkware**

Weather data provided by [Open-Meteo](https://open-meteo.com/).

Optional JSON library by [rxi](https://github.com/rxi/json.lua), licensed under MIT.
