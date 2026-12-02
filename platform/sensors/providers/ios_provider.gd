class_name IosSensorProvider
extends SensorProvider
## GDScript wrapper for a Godot iOS plugin that exposes CoreLocation.
##
## Plugin side requirements:
##   - a `.gdip` config plus a `.a` or `.xcframework` binary placed under
##     res://ios/plugins/<name>/ — the editor only auto-detects plugins inside that exact
##     directory, so this path is not movable into platform/
##   - the `.gdip` `[plist]` section injects Info.plist keys, which is where
##     NSLocationWhenInUseUsageDescription (and NSCameraUsageDescription) must be declared
##   - export for iOS requires macOS + Xcode and a Team ID + bundle identifier
## Template: https://github.com/naithar/godot_ios_plugin  (samples: godotengine/godot-ios-plugins)
##
## The upstream iOS plugin docs are flagged as possibly outdated for 4.6; confirm the
## .gdip detection flow against the installed engine before committing to this path.

const SINGLETON_CANDIDATES: Array[String] = ["GodotLocation", "IOSLocation", "LocationPlugin"]

var _singleton: Object = null


func _init() -> void:
	var detected := Capabilities.native_location_singleton()
	var names: Array[String] = []
	if not detected.is_empty():
		names.append(detected)
	for candidate: String in SINGLETON_CANDIDATES:
		if not names.has(candidate):
			names.append(candidate)
	for name: String in names:
		if Engine.has_singleton(name):
			_singleton = Engine.get_singleton(name)
			return


func provider_name() -> String:
	return "ios_plugin"


func is_available() -> bool:
	return _singleton != null


func supports(cap: String) -> bool:
	return _singleton != null and cap == "gps"


func permission_state(_cap: String) -> int:
	if _singleton == null:
		return Permission.UNSUPPORTED
	if _singleton.has_method("locationPermissionStatus"):
		return _map_status(int(_singleton.call("locationPermissionStatus")))
	return Permission.UNDETERMINED


func request_permission(cap: String) -> int:
	if not supports(cap):
		return Permission.UNSUPPORTED
	if _singleton.has_method("requestLocationPermission"):
		return _map_status(int(_singleton.call("requestLocationPermission")))
	return Permission.UNDETERMINED


func location() -> Dictionary:
	if _singleton == null:
		return {"ok": false, "reason": "no iOS location plugin registered"}
	if not _singleton.has_method("currentLocation"):
		return {"ok": false, "reason": "location plugin does not expose currentLocation()"}

	var raw: Variant = _singleton.call("currentLocation")
	if not (raw is Dictionary):
		return {"ok": false, "reason": "unexpected return type from currentLocation()"}

	var fix: Dictionary = raw
	if not fix.has("latitude") or not fix.has("longitude"):
		return {"ok": false, "reason": "location fix missing latitude/longitude"}

	return {
		"ok": true,
		"latitude": float(fix["latitude"]),
		"longitude": float(fix["longitude"]),
		"accuracy_m": float(fix.get("accuracy", -1.0)),
		"age_s": maxf(0.0, float(fix.get("age", 0.0))),
		"source": provider_name(),
	}


## Mirrors CLAuthorizationStatus values onto our provider-agnostic Permission enum.
func _map_status(status: int) -> int:
	match status:
		1, 2:  # denied, restricted
			return Permission.DENIED
		3, 4, 5:  # authorized (when in use / always)
			return Permission.GRANTED
		_:
			return Permission.UNDETERMINED