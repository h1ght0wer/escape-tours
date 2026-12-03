# Sensors and permissions

Gameplay asks gameplay questions. A story step says *"are we within 60 m of custom_house?"*
and `platform/sensors/sensor_service.gd` (autoload `Sensors`) answers it. Story JSON, puzzles
and screens never touch lat/lon, so a provider can be swapped without touching the engine.

## Layering

```
story JSON "requires"          engine/story/conditions.gd
        |                              |
        v                              v
Sensors.inside_radius("custom_house", 60)   platform/geo/geo_math.gd + target_registry.gd
        |
        v
SensorProvider (mock | android | ios | godot_builtin)
```

`platform/geo/target_registry.gd` resolves a target id to lat/lon/radius from
`content/targets/real_world_targets.json`, so a story references places by name and the
coordinates stay in one reviewable file.

## Providers

Every provider implements `SensorProvider` (`platform/sensors/providers/provider_base.gd`):
`provider_name()`, `supports(cap)`, `permission_state(cap)`, `request_permission(cap)`,
`location()`, `heading()`, `tilt()`, `steps()`, `capture_photo(dir)`. A provider that cannot
answer returns `{"ok": false, "reason": ...}` - never invented data, because a wrong GPS
reading silently breaks a clue.

Resolution is per capability (`Sensors._provider_for(cap)`), in this order:

1. `MockSensorProvider` when `Settings.use_mock_sensors` is on (the default everywhere, so the
   editor and CI can play a story).
2. The platform provider: `AndroidSensorProvider` / `IosSensorProvider` when their native
   singleton is present.
3. `GodotBuiltinSensorProvider` for what the engine exposes itself (accelerometer/gyroscope).

`platform/capabilities.gd` (autoload `Capabilities`) reports what this device can actually do -
`supported` / `unsupported` / `unknown` per capability plus a reason - and which native location
singleton name it found.

## Permissions

`platform/sensors/permissions.gd` maps a permission to the capability it serves, the Android
manifest entries, the iOS `Info.plist` keys and the rationale text id:

| Permission | Capability | Android | iOS plist |
| --- | --- | --- | --- |
| `location` | gps | `ACCESS_FINE_LOCATION`, `ACCESS_COARSE_LOCATION` | `NSLocationWhenInUseUsageDescription` |
| `camera` | camera | `CAMERA` | `NSCameraUsageDescription` |
| `activity` | steps | `ACTIVITY_RECOGNITION` | - |

`Sensors.request_permission(capability)` returns a `SensorProvider.Permission` value
(`UNSUPPORTED`, `UNDETERMINED`, `GRANTED`, `DENIED`) and emits `permission_changed`. Rendering
the rationale before asking - using `Permissions.rationale_text_id` - is the remaining piece of
the real-device milestone; the data for it is already here.

## Native plugin expectations

`AndroidSensorProvider` looks for a plugin singleton named by `Capabilities.native_location_singleton()`
(`GodotLocation`, `LocationPlugin`, `AndroidLocation`, `IOSLocation`) and expects:

```
hasLocationPermission() -> bool
requestLocationPermission() -> bool
getLastLocation() -> { "latitude": double, "longitude": double, "accuracy": double, "time": long }
```

The plugin is an Android library (AAR) built with the Godot 4 export-plugin architecture
(`Use Gradle Build` on the export preset); start from the official plugin template and samples.
If no singleton is found, the mock provider answers instead and `Capabilities.describe()` says so.

## Gates, staleness and fallbacks

- A reading is cached for `READING_MAX_AGE_SECONDS` (2 s) and re-read after that; `location()`
  forces a fresh read. `POLL_INTERVAL` (1 s) drives the `location_updated` signal.
- `inside_radius()` widens the gate by half the reported accuracy, so a 60 m clue does not fail
  because a phone indoors reported 40 m of uncertainty.
- When the device cannot answer at all, `inside_radius()` returns `available: false`, and
  `StoryRuntime` uses the step's authored `fallback` (`{"mode": "manual_confirm"}`) instead of
  blocking the story. When the group *is* measurable but not there yet, the gate stays closed
  and the play screen offers *We are here* only for the manual confirmation.

## Development helpers

These only work while the mock provider answers GPS (editor, CI, dev build) and return `false`
rather than doing nothing silently on a phone using real GPS:

- `Sensors.dev_teleport_to("custom_house")`, `Sensors.dev_set_position(lat, lon, accuracy_m)`,
  `Sensors.dev_nudge(north_m, east_m)` - the nudge goes through `GeoMath.destination_lat_lon()`, so it is
  metres and not degrees of latitude.
- `Sensors.dev_set_heading(degrees)`, `Sensors.dev_face_target("custom_house")`,
  `Sensors.dev_set_steps(count)`, `Sensors.dev_advance_steps(count)`
- `Sensors.dev_set_fix(false)` - no position at all, which is the state a step's `fallback` is authored
  for. A failed reading clears the cached one, so the gate reports `available: false` instead of reusing
  the last position this phone had.
- Seeded from outside a run, in dev builds only: `-- --gps 55.69065,12.57221,40 --heading 90 --steps 1200
  --no-gps`, the matching `ESCAPE_TOURS_*` environment variables, or `user://dev_sensors.json`
  (`{"latitude": 55.6917, "longitude": 12.5683, "accuracy_m": 8.0, "heading": 90.0, "steps": 1200}`).
- In play: the *Sensor debug* panel on the play screen (`game/play/debug_panel.gd`) offers the same as
  controls, including *Stand at …* for the places the loaded story names (`Story.target_ids()`) and
  *Remember this position*, which writes `user://dev_sensors.json` for the next run.

`-- --real-sensors` (DevConfig) refuses the simulated providers when you are testing on a device.