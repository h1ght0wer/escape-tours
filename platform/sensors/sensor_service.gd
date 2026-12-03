extends Node
## Single entry point for device data (autoload name: `Sensors`).
##
## Gameplay asks for a *gameplay* answer ("are we within 60 m of custom_house?"), never
## for raw lat/lon. That keeps story JSON and puzzle code free of platform concerns and
## lets providers be swapped per platform without touching the engine layer.
##
## Provider resolution is capability-by-capability: the mock provider fills everything
## when simulated sensors are enabled, otherwise a real device plugin wins where it
## exists and the engine's built-in motion sensors fill the next slot.

const POLL_INTERVAL := 1.0
## How long a cached position may be reused before the provider is asked again. Long
## enough that a story step does not re-query GPS dozens of times, short enough that a
## group that has walked to the next clue is not told they are still 200 m away.
const READING_MAX_AGE_SECONDS := 2.0

var providers: Array[SensorProvider] = []
var last_location: Dictionary = {}
var last_errors: Dictionary = {}

signal location_updated(info: Dictionary)
signal permission_changed(capability: String, state: int)

var _resolved: Dictionary = {}
var _poll_accumulator := 0.0
var _mock_provider: MockSensorProvider = null
var _last_read_unix := 0.0


func _ready() -> void:
	_build_providers()
	Log.info("Sensors: %s" % summary(), "Sensors")
	# Settings -> Simulated sensors has to take effect now rather than at the next launch: a PC test
	# session switches between the simulated provider and the real ones, and the debug panel reports
	# which one it is talking to.
	Settings.setting_changed.connect(_on_setting_changed)


## Re-resolve every provider from the current settings and platform, and read once so the next gate
## is not measured against a reading from a provider that no longer exists.
func rebuild_providers() -> void:
	_build_providers()
	last_location.clear()
	_last_read_unix = 0.0
	location()
	Log.info("Sensors: %s" % summary(), "Sensors")


func _on_setting_changed(key: String, _value: Variant) -> void:
	if key == "use_mock_sensors":
		rebuild_providers()


func _process(delta: float) -> void:
	_poll_accumulator += delta
	if _poll_accumulator < POLL_INTERVAL:
		return
	_poll_accumulator = 0.0
	if _resolved.has("gps"):
		var info := location()
		if bool(info.get("ok", false)):
			location_updated.emit(info)


# --- Gameplay-facing API ------------------------------------------------------

## {"ok": bool, "latitude", "longitude", "accuracy_m", "age_s", "source"} or {"ok": false, "reason": ...}
func location() -> Dictionary:
	var provider := _provider_for("gps")
	if provider == null:
		last_errors["gps"] = "no provider available for gps"
		return {"ok": false, "reason": last_errors["gps"], "capability": "gps"}
	_last_read_unix = Time.get_unix_time_from_system()
	var info: Dictionary = provider.location()
	if bool(info.get("ok", false)):
		last_location = info
		last_errors.erase("gps")
	else:
		# A failed reading clears the cached one. Keeping the last good position alive is how a phone
		# that lost its fix would keep playing a story at a place it no longer stands at - inventing a
		# reading is worse than refusing one (guidelines §8).
		last_location = {}
		last_errors["gps"] = String(info.get("reason", "unknown location failure"))
	return info


## The reading gameplay should use: the cached one while it is fresh, a new one as soon
## as it is not.
func current_location() -> Dictionary:
	if last_location.is_empty() or Time.get_unix_time_from_system() - _last_read_unix > READING_MAX_AGE_SECONDS:
		location()
	return last_location


## Distance in metres to a registry target, or -1.0 when it cannot be answered.
func distance_to_target(target_id: String) -> float:
	var target := TargetRegistry.get_target(target_id)
	if target.is_empty():
		last_errors["target"] = "unknown target id '%s'" % target_id
		return -1.0
	var reading := current_location()
	if not bool(reading.get("ok", false)):
		return -1.0
	return GeoMath.distance_m(
		float(reading["latitude"]), float(reading["longitude"]),
		float(target["latitude"]), float(target["longitude"])
	)


## {"ok", "available", "distance_m", "effective_radius_m", "reason"}
## `available` false means the device cannot answer at all -> use the step's fallback.
func inside_radius(target_id: String, radius_m: float) -> Dictionary:
	var target := TargetRegistry.get_target(target_id)
	if target.is_empty():
		return {"ok": false, "available": false, "distance_m": -1.0, "reason": "unknown target '%s'" % target_id}

	var distance := distance_to_target(target_id)
	if distance < 0.0:
		return {
			"ok": false,
			"available": false,
			"distance_m": -1.0,
			"reason": String(last_errors.get("gps", "no location reading available")),
		}

	# Widen the gate by a share of the reported accuracy: a 60 m clue should not fail
	# because a phone indoors reported 40 m of uncertainty.
	var accuracy := maxf(0.0, float(current_location().get("accuracy_m", 0.0)))
	var effective := radius_m + accuracy * 0.5
	return {
		"ok": distance <= effective,
		"available": true,
		"distance_m": distance,
		"effective_radius_m": effective,
		"target_label": TargetRegistry.label(target_id),
		"distance_text": GeoMath.format_distance(distance),
	}


func heading() -> Dictionary:
	var provider := _provider_for("compass")
	if provider == null:
		return {"ok": false, "reason": "no provider available for compass"}
	return provider.heading()


## Bearing the player must turn to face a target: {"ok", "turn_degrees", "target_bearing"}.
func relative_bearing(target_id: String) -> Dictionary:
	var target := TargetRegistry.get_target(target_id)
	if target.is_empty():
		return {"ok": false, "reason": "unknown target '%s'" % target_id}
	var reading := current_location()
	if not bool(reading.get("ok", false)):
		return {"ok": false, "reason": String(last_errors.get("gps", "no location reading available"))}

	var target_bearing := GeoMath.bearing_deg(
		float(reading["latitude"]), float(reading["longitude"]),
		float(target["latitude"]), float(target["longitude"])
	)
	var device_heading := heading()
	if not bool(device_heading.get("ok", false)):
		return {
			"ok": true,
			"turn_degrees": 0.0,
			"target_bearing": target_bearing,
			"has_device_heading": false,
			"reason": "no compass; direction must be presented as text",
		}
	return {
		"ok": true,
		"turn_degrees": GeoMath.turn_from(float(device_heading["degrees"]), target_bearing),
		"target_bearing": target_bearing,
		"has_device_heading": true,
	}


func tilt() -> Dictionary:
	var provider := _provider_for("tilt")
	if provider == null:
		return {"ok": false, "reason": "no provider available for tilt"}
	return provider.tilt()


func steps() -> Dictionary:
	var provider := _provider_for("steps")
	if provider == null:
		return {"ok": false, "reason": "no provider available for steps"}
	return provider.steps()


func capture_photo() -> Dictionary:
	var provider := _provider_for("camera")
	if provider == null:
		return {"ok": false, "reason": "no provider available for camera"}
	var result: Dictionary = provider.capture_photo(PhotoCapture.PHOTO_DIR)
	if not bool(result.get("ok", false)):
		last_errors["camera"] = String(result.get("reason", "photo capture failed"))
	return result


func request_permission(capability: String) -> int:
	var provider := _provider_for(capability)
	if provider == null:
		return SensorProvider.Permission.UNSUPPORTED
	var state := provider.request_permission(capability)
	permission_changed.emit(capability, state)
	return state


func permission_state(capability: String) -> int:
	var provider := _provider_for(capability)
	if provider == null:
		return SensorProvider.Permission.UNSUPPORTED
	return provider.permission_state(capability)


func can_answer(capability: String) -> bool:
	return _provider_for(capability) != null


func summary() -> String:
	var parts: PackedStringArray = []
	for capability: String in Capabilities.CAPABILITIES:
		var provider := _provider_for(capability)
		if provider != null:
			parts.append("%s=%s" % [capability, provider.provider_name()])
		else:
			parts.append("%s=none" % capability)
	return ", ".join(parts)


# --- Development helpers ------------------------------------------------------

## Development helpers. These only work while the mock provider is the one answering the capability
## in question, which is the case in the editor, in CI and in a dev build with simulated sensors on.
## They return false instead of silently doing nothing on a phone that is using real GPS, and a screen
## that offers them has to say so rather than leave a tester pressing dead buttons
## (`game/play/debug_panel.gd`).

func dev_inputs_available() -> bool:
	return _mock_is_answering("gps")


func dev_teleport_to(target_id: String) -> bool:
	if not _mock_is_answering("gps"):
		return false
	if not _mock_provider.teleport_to_target(target_id):
		return false
	_refresh_dev_reading()
	return true


## accuracy_m < 0 keeps the accuracy the provider already has, so nudging a position cannot quietly
## sharpen the reading a gate is being measured against.
func dev_set_position(latitude: float, longitude: float, accuracy_m: float = -1.0) -> bool:
	if not _mock_is_answering("gps"):
		return false
	if absf(latitude) > 90.0 or absf(longitude) > 180.0:
		last_errors["gps"] = "latitude must be -90..90 and longitude -180..180"
		return false
	_mock_provider.set_simulated_position(latitude, longitude, accuracy_m)
	_refresh_dev_reading()
	return true


## Move the simulated phone by metres north and east. Metres, not coordinate deltas: a gate measures
## metres, and a debug input that added metres to a latitude would move the phone 111 km each time.
func dev_nudge(north_m: float, east_m: float) -> bool:
	if not _mock_is_answering("gps"):
		return false
	if not _mock_provider.nudge_m(north_m, east_m):
		return false
	_refresh_dev_reading()
	return true


## Switch the simulated fix off to prove that a step's authored fallback really is reachable, then
## back on to resume the walk that was interrupted. The coordinates survive the switch.
func dev_set_fix(has_fix: bool) -> bool:
	if not _mock_is_answering("gps"):
		return false
	_mock_provider.set_fix_available(has_fix)
	_refresh_dev_reading()
	return true


func dev_fix_available() -> bool:
	return _mock_provider != null and _mock_provider.fix_available()


func dev_set_heading(degrees: float) -> bool:
	if _mock_provider == null:
		return false
	_mock_provider.set_heading(degrees)
	_resolved.erase("compass")
	return true


## Turn the simulated compass to face a target: how a facing clue gets tested on a desk, and how a
## tester checks that `relative_bearing()` reports the turn rather than a raw bearing.
func dev_face_target(target_id: String) -> bool:
	if not _mock_is_answering("gps"):
		return false
	var target := TargetRegistry.get_target(target_id)
	if target.is_empty():
		last_errors["target"] = "unknown target id '%s'" % target_id
		return false
	var reading := current_location()
	if not bool(reading.get("ok", false)):
		return false
	_mock_provider.set_heading(GeoMath.bearing_deg(
		float(reading["latitude"]), float(reading["longitude"]),
		float(target["latitude"]), float(target["longitude"])
	))
	_resolved.erase("compass")
	return true


func dev_set_steps(count: int) -> bool:
	if not _mock_is_answering("steps"):
		return false
	_mock_provider.set_step_count(count)
	return true


func dev_advance_steps(count: int) -> bool:
	if not _mock_is_answering("steps"):
		return false
	_mock_provider.advance_steps(count)
	return true


## Remember the simulated reading in user://dev_sensors.json so the next run starts there, which is
## what makes a laptop a stand-in for a phone between sessions. Only the simulated provider can be
## saved this way - a real position is never written to disk.
func dev_save_sim_config() -> Dictionary:
	if _mock_provider == null:
		return {"ok": false, "reason": "there is no simulated provider to save"}
	return _mock_provider.save_config()


func dev_clear_sim_config() -> Dictionary:
	if _mock_provider == null:
		return {"ok": false, "reason": "there is no simulated provider to save"}
	return _mock_provider.clear_config()


## Dev aid: put the simulated phone in the permission state a real phone would be in - not asked yet,
## allowed, or refused - so the explain-before-asking flow (OI-03) can be walked and asserted on a laptop.
## Returns false when the mock provider is not the one answering that capability: a real device's OS
## permission is not something a dev flag may pretend to control (guidelines §8).
func dev_set_permission(capability: String, state: int) -> bool:
	if not _mock_is_answering(capability):
		return false
	var set := _mock_provider.set_permission_state(capability, state)
	if set:
		permission_changed.emit(capability, state)
	return set


## Back to the state a laptop is normally in: this phone has already been asked and said yes.
func dev_reset_permissions() -> bool:
	if _mock_provider == null:
		return false
	_mock_provider.reset_permission_states()
	for capability: String in Capabilities.CAPABILITIES:
		if _mock_is_answering(capability):
			permission_changed.emit(capability, SensorProvider.Permission.GRANTED)
	return true


func _mock_is_answering(capability: String) -> bool:
	return _mock_provider != null and _provider_for(capability) == _mock_provider


func _mock_is_answering_gps() -> bool:
	return _mock_is_answering("gps")


## A teleported position must be visible to the next gate in the same frame, not after the
## next poll tick.
func _refresh_dev_reading() -> void:
	_last_read_unix = 0.0
	var info := location()
	if bool(info.get("ok", false)):
		location_updated.emit(info)


# --- Provider resolution ------------------------------------------------------

func _build_providers() -> void:
	providers.clear()
	_resolved.clear()
	_mock_provider = null

	var native: Array[SensorProvider] = []
	match OS.get_name():
		"Android":
			var android := AndroidSensorProvider.new()
			if android.is_available():
				native.append(android)
		"iOS":
			var ios := IosSensorProvider.new()
			if ios.is_available():
				native.append(ios)
	var builtin := GodotBuiltinSensorProvider.new()
	native.append(builtin)

	var mock := MockSensorProvider.new()
	_mock_provider = mock

	# Simulated readings first: a dev build on a phone should behave exactly like the
	# editor build unless the developer opts out (Settings.use_mock_sensors = false).
	if bool(Settings.get_value("use_mock_sensors", true)):
		providers.append(mock)
	for provider: SensorProvider in native:
		providers.append(provider)

	Capabilities.set_provider_name("simulated+device" if providers[0] is MockSensorProvider else "device")

	for capability: String in Capabilities.CAPABILITIES:
		var provider := _first_supporting(capability)
		if provider == null:
			Capabilities.report(capability, "unsupported", "no provider supports it")
			continue
		_resolved[capability] = provider
		if provider is MockSensorProvider:
			Capabilities.report(capability, "simulated", "simulated by mock provider")
		elif provider is GodotBuiltinSensorProvider:
			Capabilities.report(capability, "supported", "engine built-in sensor")
		else:
			Capabilities.report(capability, "supported", provider.provider_name())


func _first_supporting(capability: String) -> SensorProvider:
	for provider: SensorProvider in providers:
		if provider.supports(capability):
			return provider
	return null


func _provider_for(capability: String) -> SensorProvider:
	if _resolved.has(capability):
		return _resolved[capability]
	var provider := _first_supporting(capability)
	if provider != null:
		_resolved[capability] = provider
	return provider