# ADR-0007: sensors are capabilities, and the simulated provider answers by default

Status: accepted.

## Context

The engine asks gameplay questions ("are we within 60 m of `custom_house`?"), not GPS questions.
Development happens on laptops that have no GPS at all, CI has no device, and a real phone can
refuse a permission. If lat/lon reached the engine and the UI, a story would not run on the machine
writing it and no story check would ever run unattended.

## Decision

`platform/sensors/sensor_service.gd` (autoload `Sensors`) exposes capability-shaped calls -
`inside_radius(target_id, radius_m)`, `location()`, `heading()`, `tilt()`, `steps()`,
`capture_photo(dir)`, `request_permission(capability)` - and resolves each call to a provider
(`Sensors._provider_for(capability)`) in this order:

1. `MockSensorProvider` while `Settings.use_mock_sensors` is on - **the default on every platform**,
   so the editor, CI and a laptop build can play a story end to end.
2. `AndroidSensorProvider` / `IosSensorProvider` when their native singleton exists.
3. `GodotBuiltinSensorProvider` for what the engine exposes itself (accelerometer, gyroscope).

Every provider implements `SensorProvider` (`platform/sensors/providers/provider_base.gd`). A
provider that cannot answer returns `{"ok": false, "reason": ...}` and never invents a reading -
a wrong GPS value silently breaks a clue, so honesty is cheaper than a guess.
`platform/capabilities.gd` (autoload `Capabilities`) reports `supported` / `unsupported` / `unknown`
per capability plus a reason, and the main menu prints it.

Readings are cached for `READING_MAX_AGE_SECONDS` (2 s), polled every `POLL_INTERVAL` (1 s), and
`inside_radius()` widens the gate by half the reported accuracy. `-- --real-sensors` (DevConfig)
refuses the simulated providers when testing on a device. Dev aids (`Sensors.dev_teleport_to()`,
`dev_set_position()`, `dev_set_heading()`, `dev_advance_steps()`, `user://dev_sensors.json`) work
only while the mock provider answers GPS and return `false` instead of doing nothing silently.

## What it buys

- Stories are playable and testable with no device, and the same engine code runs on a phone
  unchanged.
- A provider can be swapped, added or degraded without touching `engine/`, `ui/` or story JSON.
- A user can see what the build can actually sense before starting a story.

## What it costs

- Simulated sensors on by default means a demo can look like it works when nothing is being sensed;
  the menu says so out loud, and `--real-sensors` is the honest path.
- The real path is untested: no export presets and no location plugin exist yet, so only the
  degradation is proven (see OI-02).
- The permission rationale UI (`Permissions.rationale_text_id`) is authored but not rendered - the
  OS prompt currently arrives without an explanation.

## When to revisit

When the first Android build exists with a Gradle-build plugin: keep `SensorProvider` as the seam,
flip the default to real providers on device, and build the rationale UI before the OS asks.
