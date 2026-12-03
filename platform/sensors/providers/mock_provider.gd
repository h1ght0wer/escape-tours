class_name MockSensorProvider
extends SensorProvider
## Scripted stand-in for the device sensors.
##
## This is what makes a GPS/photo escape room developable: the whole game is playable
## and regression-testable from the editor without a phone, and CI can replay a story
## deterministically. The simulated position defaults to standing next to the first
## target in the registry so a fresh checkout can play a story immediately.
##
## Optional overrides, read once per run, highest first:
##   1. command line / environment (`DevConfig.debug_*`):
##      `-- --gps 55.69065,12.57221,40 --heading 90 --steps 1200 --no-gps`
##   2. user://dev_sensors.json
##      { "latitude": 55.6917, "longitude": 12.5683, "accuracy_m": 8.0, "heading": 90.0, "steps": 1200 }
##   3. standing next to the first target in the registry
##
## A turned-off fix keeps the coordinates it had, because the debug panel turns the fix back on to
## resume the walk it was testing.

const SIM_CONFIG_PATH := "user://dev_sensors.json"

var _latitude: float = 0.0
var _longitude: float = 0.0
var _heading: float = 0.0
var _steps: int = 0
var _has_coordinates := false
var _fix_available := true
var _accuracy_m: float = 8.0
## What the simulated phone has been told about each capability. Empty means "this phone has already
## been asked and said yes", which is the state a laptop is always in - there is no OS prompt here.
## `set_permission_state()` is how a developer or a check stands in for the states a real phone is in.
var _permission_states: Dictionary = {}


func _init() -> void:
	_load_sim_config()
	_apply_debug_inputs()
	if not _has_coordinates:
		_stand_next_to_first_target()


func provider_name() -> String:
	return "mock"


func supports(cap: String) -> bool:
	return cap in ["gps", "camera", "compass", "tilt", "steps"]


func permission_state(cap: String) -> int:
	if not supports(cap):
		return Permission.UNSUPPORTED
	return int(_permission_states.get(cap, Permission.GRANTED))


## The simulated answer to being asked: yes, whenever this provider answers the capability at all - which
## is what a prompt that was explained first usually gets. The states a real phone sits in before that
## answer (not asked yet, already refused) are what `set_permission_state()` puts the simulated phone in,
## so the screen that stands in front of the prompt is the thing a check can render (OI-03).
func request_permission(cap: String) -> int:
	if not supports(cap):
		return Permission.UNSUPPORTED
	_permission_states[cap] = Permission.GRANTED
	return Permission.GRANTED


## Dev aid: put the simulated phone in the permission state a real phone would be in, so the
## explain-before-asking flow is walkable on a laptop and assertable in a check (OI-03). Deliberately
## not written to `user://dev_sensors.json`: the next run should start from a phone that already said
## yes, not from a refusal somebody simulated an hour ago.
func set_permission_state(cap: String, state: int) -> bool:
	if not supports(cap):
		return false
	_permission_states[cap] = state
	return true


func reset_permission_states() -> void:
	_permission_states.clear()


func location() -> Dictionary:
	if not _has_coordinates:
		return {"ok": false, "reason": "mock provider has no simulated position"}
	if not _fix_available:
		# A refused reading, not a fake one: this is how a desk test exercises the authored
		# fallback a story declares for a phone that cannot see the clue (ADR-0008).
		return {"ok": false, "reason": "simulated GPS fix is switched off"}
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

## accuracy_m < 0 keeps the accuracy the provider already had: nudging a position must not silently
## sharpen the reading a gate is being tested against.
func set_simulated_position(latitude: float, longitude: float, accuracy_m: float = -1.0) -> void:
	_latitude = latitude
	_longitude = longitude
	if accuracy_m >= 0.0:
		_accuracy_m = accuracy_m
	_has_coordinates = true


func simulated_latitude() -> float:
	return _latitude


func simulated_longitude() -> float:
	return _longitude


func simulated_accuracy_m() -> float:
	return _accuracy_m


func has_simulated_position() -> bool:
	return _has_coordinates


func fix_available() -> bool:
	return _fix_available


## Move by metres north/east using the same earth maths the gates measure with. Adding metres to a
## latitude would have moved the phone 111 km and every gate would have read a group miles away.
func nudge_m(north_m: float, east_m: float) -> bool:
	if not _has_coordinates:
		return false
	var moved := GeoMath.destination_lat_lon(_latitude, _longitude, 0.0, north_m)
	moved = GeoMath.destination_lat_lon(moved.x, moved.y, 90.0, east_m)
	set_simulated_position(moved.x, moved.y)
	return true


## Switch the simulated fix off or on. The coordinates survive, so switching it back on resumes the
## walk that was interrupted rather than starting a new one somewhere else.
func set_fix_available(has_fix: bool) -> void:
	_fix_available = has_fix


func teleport_to_target(target_id: String, offset_m: float = 5.0) -> bool:
	var target := TargetRegistry.get_target(target_id)
	if target.is_empty():
		return false
	_latitude = float(target["latitude"])
	_longitude = float(target["longitude"])
	# A few metres south so `distance_to_target` is non-zero but well inside radius.
	_latitude -= offset_m / 111320.0
	_accuracy_m = 4.0
	_has_coordinates = true
	return true


func set_heading(degrees: float) -> void:
	_heading = GeoMath.wrap_deg(degrees)


func set_step_count(count: int) -> void:
	_steps = maxi(0, count)


func advance_steps(count: int) -> void:
	_steps = maxi(0, _steps + count)


## Write the current simulated reading where the next run will pick it up. This is the difference
## between "the laptop is by the clock tower for this session" and "the laptop starts there".
func save_config() -> Dictionary:
	if not _has_coordinates:
		return {"ok": false, "reason": "the simulated provider has no position to save"}
	var payload := {
		"latitude": _latitude,
		"longitude": _longitude,
		"accuracy_m": _accuracy_m,
		"heading": _heading,
		"steps": _steps,
	}
	var file := FileAccess.open(SIM_CONFIG_PATH, FileAccess.WRITE)
	if file == null:
		return {"ok": false, "reason": "could not write %s" % SIM_CONFIG_PATH}
	file.store_string(JSON.stringify(payload, "  "))
	return {"ok": true, "reason": "", "path": SIM_CONFIG_PATH}


func clear_config() -> Dictionary:
	if not FileAccess.file_exists(SIM_CONFIG_PATH):
		return {"ok": false, "reason": "there is no saved simulated position to remove"}
	# DirAccess wants a real filesystem path, not a user:// one (ADR-0013).
	if DirAccess.remove_absolute(ProjectSettings.globalize_path(SIM_CONFIG_PATH)) != OK:
		return {"ok": false, "reason": "could not remove %s" % SIM_CONFIG_PATH}
	return {"ok": true, "reason": "", "path": SIM_CONFIG_PATH}


func _stand_next_to_first_target() -> void:
	for id: String in TargetRegistry.known_ids():
		if teleport_to_target(id):
			return
	_latitude = 0.0
	_longitude = 0.0
	_has_coordinates = false


## Command line and environment beat user://dev_sensors.json: an explicit argument is the tester
## saying "where this run starts", and it should not lose to a leftover file.
func _apply_debug_inputs() -> void:
	var position: Dictionary = DevConfig.debug_position()
	if bool(position.get("ok", false)):
		set_simulated_position(
			float(position["latitude"]),
			float(position["longitude"]),
			float(position.get("accuracy_m", -1.0))
		)

	var heading := DevConfig.debug_heading()
	if not is_nan(heading):
		set_heading(heading)

	var steps := DevConfig.debug_steps()
	if steps >= 0:
		set_step_count(steps)

	if DevConfig.debug_no_fix():
		_fix_available = false


func _load_sim_config() -> void:
	if not FileAccess.file_exists(SIM_CONFIG_PATH):
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(SIM_CONFIG_PATH))
	if not (parsed is Dictionary):
		push_warning("%s must contain a JSON object" % SIM_CONFIG_PATH)
		return
	var config: Dictionary = parsed
	if config.has("latitude") and config.has("longitude"):
		set_simulated_position(float(config["latitude"]), float(config["longitude"]), float(config.get("accuracy_m", -1.0)))
	if config.has("heading"):
		set_heading(float(config["heading"]))
	if config.has("steps"):
		set_step_count(int(config["steps"]))
	if bool(config.get("no_fix", false)):
		_fix_available = false