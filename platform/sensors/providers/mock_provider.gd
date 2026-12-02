class_name MockSensorProvider
extends SensorProvider
## Scripted stand-in for the device sensors.
##
## This is what makes a GPS/photo escape room developable: the whole game is playable
## and regression-testable from the editor without a phone, and CI can replay a story
## deterministically. The simulated position defaults to standing next to the first
## target in the registry so a fresh checkout can play a story immediately.
##
## Optional override (read once per run): user://dev_sensors.json
##   { "latitude": 55.6917, "longitude": 12.5683, "heading": 90.0, "steps": 1200 }

const SIM_CONFIG_PATH := "user://dev_sensors.json"

var _latitude: float = 0.0
var _longitude: float = 0.0
var _heading: float = 0.0
var _steps: int = 0
var _position_valid := false
var _accuracy_m: float = 8.0


func _init() -> void:
	_load_sim_config()
	if not _position_valid:
		_stand_next_to_first_target()


func provider_name() -> String:
	return "mock"


func supports(cap: String) -> bool:
	return cap in ["gps", "camera", "compass", "tilt", "steps"]


func permission_state(_cap: String) -> int:
	return Permission.GRANTED


func request_permission(cap: String) -> int:
	return Permission.GRANTED if supports(cap) else Permission.UNSUPPORTED


func location() -> Dictionary:
	if not _position_valid:
		return {"ok": false, "reason": "mock provider has no simulated position"}
	return {
		"ok": true,
		"latitude": _latitude,
		"longitude": _longitude,
		"accuracy_m": _accuracy_m,
		"age_s": 0.0,
		"source": provider_name(),
	}


func heading() -> Dictionary:
	return {"ok": true, "degrees": _heading, "source": provider_name()}


func tilt() -> Dictionary:
	# A flat, slightly wobbling device: enough for tilt puzzles to behave.
	var wobble := 0.05 * sin(float(Time.get_ticks_msec()) / 900.0)
	return {"ok": true, "value": Vector3(wobble, wobble, 9.81), "source": provider_name()}


func steps() -> Dictionary:
	return {"ok": true, "count": _steps, "source": provider_name()}


func capture_photo(target_dir: String) -> Dictionary:
	var result := PhotoCapture.simulate(target_dir)
	result["source"] = provider_name()
	return result


# --- Development helpers (never called by gameplay code) -----------------------

func set_simulated_position(latitude: float, longitude: float, accuracy_m: float = 8.0) -> void:
	_latitude = latitude
	_longitude = longitude
	_accuracy_m = accuracy_m
	_position_valid = true


func teleport_to_target(target_id: String, offset_m: float = 5.0) -> bool:
	var target := TargetRegistry.get_target(target_id)
	if target.is_empty():
		return false
	_latitude = float(target["latitude"])
	_longitude = float(target["longitude"])
	# A few metres south so `distance_to_target` is non-zero but well inside radius.
	_latitude -= offset_m / 111320.0
	_accuracy_m = 4.0
	_position_valid = true
	return true


func set_heading(degrees: float) -> void:
	_heading = GeoMath.wrap_deg(degrees)


func set_step_count(count: int) -> void:
	_steps = maxi(0, count)


func advance_steps(count: int) -> void:
	_steps = maxi(0, _steps + count)


func _stand_next_to_first_target() -> void:
	for id: String in TargetRegistry.known_ids():
		if teleport_to_target(id):
			return
	_latitude = 0.0
	_longitude = 0.0
	_position_valid = false


func _load_sim_config() -> void:
	if not FileAccess.file_exists(SIM_CONFIG_PATH):
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(SIM_CONFIG_PATH))
	if not (parsed is Dictionary):
		push_warning("%s must contain a JSON object" % SIM_CONFIG_PATH)
		return
	var config: Dictionary = parsed
	if config.has("latitude") and config.has("longitude"):
		set_simulated_position(float(config["latitude"]), float(config["longitude"]), float(config.get("accuracy_m", 8.0)))
	if config.has("heading"):
		set_heading(float(config["heading"]))
	if config.has("steps"):
		set_step_count(int(config["steps"]))