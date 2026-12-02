extends Node
## What this device can actually do (autoload name: `Capabilities`).
##
## This is the single place that decides whether GPS/camera are real, simulated or
## missing. The story runtime reads it to decide whether a step needs its
## `"fallback"` branch, which is what keeps a GPS-dependent story playable on a
## desktop build, on iOS before the location plugin lands, or when the player
## declines the permission prompt.

enum Support { UNKNOWN, SUPPORTED, SIMULATED, UNSUPPORTED }

const CAPABILITIES: Array[String] = ["gps", "camera", "compass", "tilt", "steps", "vibrate"]

## Singleton names that a native GPS provider must expose (see platform/sensors/providers/).
const LOCATION_SINGLETONS: Array[String] = ["GodotLocation", "LocationPlugin", "AndroidLocation", "IOSLocation"]

var provider_name: String = "none"
var _state: Dictionary = {}

signal capabilities_changed


func _ready() -> void:
	for cap: String in CAPABILITIES:
		_record(cap, Support.UNKNOWN, "not probed")
	_probe()


func has_support(cap: String) -> bool:
	var entry := _entry(cap)
	return entry["support"] == Support.SUPPORTED or entry["support"] == Support.SIMULATED


func is_simulated(cap: String) -> bool:
	return _entry(cap)["support"] == Support.SIMULATED


## True when at least one capability is being faked, which the UI must always disclose.
func simulated() -> bool:
	for cap: String in CAPABILITIES:
		if is_simulated(cap):
			return true
	return false


func support_level(cap: String) -> int:
	return _entry(cap)["support"]


func reason_for(cap: String) -> String:
	return String(_entry(cap)["reason"])


## Called by a sensor provider once it knows what it can deliver.
## `level` is a string ("supported" | "simulated" | "unsupported") on purpose: enum
## constants declared in an autoload script are not reachable from another script through
## the autoload instance, so a string contract is what actually compiles and runs.
func report(cap: String, level: String, why: String) -> void:
	_record(cap, _level_from_name(level), why)


func level_name(cap: String) -> String:
	return _support_name(_entry(cap)["support"])


func set_provider_name(name: String) -> void:
	provider_name = name
	capabilities_changed.emit()


func native_location_singleton() -> String:
	for candidate: String in LOCATION_SINGLETONS:
		if Engine.has_singleton(candidate):
			return candidate
	return ""


func describe() -> String:
	var lines: PackedStringArray = []
	for cap: String in CAPABILITIES:
		var entry := _entry(cap)
		lines.append("%s=%s (%s)" % [cap, _support_name(entry["support"]), entry["reason"]])
	return "provider=%s | %s" % [provider_name, ", ".join(lines)]


func _probe() -> void:
	var platform := OS.get_name()
	var running_in_editor := Engine.is_editor_hint()

	# Motion sensors are part of the engine on Android and iOS. Some of the getters
	# are platform gated, so probe instead of assuming (get_compass and
	# get_device_orientation are absent on desktop builds, for example).
	_record("compass", Support.UNSUPPORTED, "no compass getter available")
	if _input_callable("get_compass"):
		_record("compass", Support.SUPPORTED, "Input.get_compass()")
	_record("tilt", Support.UNSUPPORTED, "no motion getters available")
	if _input_callable("get_accelerometer") or _input_callable("get_gyroscope"):
		_record("tilt", Support.SUPPORTED, "Input accelerometer/gyroscope")

	match platform:
		"Android", "iOS":
			var singleton := native_location_singleton()
			if singleton.is_empty():
				_record("gps", Support.UNSUPPORTED, "no native location plugin registered yet")
			else:
				_record("gps", Support.SUPPORTED, "plugin singleton '%s'" % singleton)
			_record("camera", Support.UNSUPPORTED, "native camera provider not wired yet (milestone M3/M4)")
			# Vibration is available through Input.on_device_vibration in engine builds.
			_record("vibrate", Support.SUPPORTED, "engine vibration on handheld builds")
		_:
			_record("gps", Support.UNSUPPORTED, "no GPS on %s; use simulated provider" % platform)
			_record("camera", Support.UNSUPPORTED, "no device camera assumed on %s" % platform)
			_record("vibrate", Support.UNSUPPORTED, "no vibration on %s" % platform)

	if running_in_editor:
		Log.info("Editor run: simulated providers will fill unsupported capabilities", "Capabilities")

	Log.info("Capabilities: %s" % describe(), "Capabilities")


func _input_callable(method: String) -> bool:
	return Input.has_method(method)


func _entry(cap: String) -> Dictionary:
	if not _state.has(cap):
		_state[cap] = {"support": Support.UNKNOWN, "reason": "capability not probed: %s" % cap}
	return _state[cap]


func _record(cap: String, support: int, why: String) -> void:
	_state[cap] = {"support": support, "reason": why}


func _level_from_name(level: String) -> int:
	match level:
		"supported":
			return Support.SUPPORTED
		"simulated":
			return Support.SIMULATED
		"unsupported":
			return Support.UNSUPPORTED
		_:
			push_warning("Unknown capability level '%s'" % level)
			return Support.UNKNOWN


func _support_name(support: int) -> String:
	match support:
		Support.SUPPORTED:
			return "supported"
		Support.SIMULATED:
			return "simulated"
		Support.UNSUPPORTED:
			return "unsupported"
		_:
			return "unknown"