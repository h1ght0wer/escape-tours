class_name AndroidSensorProvider
extends SensorProvider
## GDScript wrapper for a Godot Android plugin (v2 architecture) that exposes location.
##
## Plugin side requirements (Godot 4.2+):
##   - an Android library (AAR) whose init class extends GodotPlugin, packaged with the
##     EditorExportPlugin format; start from https://github.com/m4gr3d/Godot-Android-Plugin-Template
##     and the reference implementations in https://github.com/m4gr3d/Godot-Android-Samples
##   - Export preset -> Gradle Build -> "Use Gradle Build" = true (also required for AAB)
##   - ACCESS_FINE_LOCATION / ACCESS_COARSE_LOCATION declared in the AndroidManifest
## Godot reaches the plugin through Engine.get_singleton("<PluginName>"), which is why
## this wrapper probes Capabilities.native_location_singleton() instead of hardcoding one.
##
## Expected plugin API (documented in docs/sensors_and_permissions.md):
##   hasLocationPermission() -> bool
##   requestLocationPermission() -> bool
##   getLastLocation() -> { "latitude": double, "longitude": double, "accuracy": double, "time": long }

const EXPECTED_METHODS: Array[String] = ["getLastLocation", "hasLocationPermission", "requestLocationPermission"]

var _singleton: Object = null


func _init() -> void:
	var name := Capabilities.native_location_singleton()
	if name.is_empty():
		return
	_singleton = Engine.get_singleton(name)


func provider_name() -> String:
	return "android_plugin"


func is_available() -> bool:
	return _singleton != null


func supports(cap: String) -> bool:
	return _singleton != null and cap == "gps"


func permission_state(_cap: String) -> int:
	if _singleton == null:
		return Permission.UNSUPPORTED
	if _singleton.has_method("hasLocationPermission"):
		return Permission.GRANTED if bool(_singleton.call("hasLocationPermission")) else Permission.UNDETERMINED
	return Permission.UNDETERMINED


func request_permission(cap: String) -> int:
	if not supports(cap):
		return Permission.UNSUPPORTED
	if _singleton.has_method("requestLocationPermission"):
		return Permission.GRANTED if bool(_singleton.call("requestLocationPermission")) else Permission.DENIED
	return Permission.UNDETERMINED


func location() -> Dictionary:
	if _singleton == null:
		return {"ok": false, "reason": "no Android location plugin registered"}
	if not _singleton.has_method("getLastLocation"):
		return {"ok": false, "reason": "location plugin does not expose getLastLocation()"}

	var raw: Variant = _singleton.call("getLastLocation")
	if raw == null:
		return {"ok": false, "reason": "no location fix yet"}
	if not (raw is Dictionary):
		return {"ok": false, "reason": "unexpected return type from getLastLocation()"}

	var fix: Dictionary = raw
	if not fix.has("latitude") or not fix.has("longitude"):
		return {"ok": false, "reason": "location fix missing latitude/longitude"}

	return {
		"ok": true,
		"latitude": float(fix["latitude"]),
		"longitude": float(fix["longitude"]),
		"accuracy_m": float(fix.get("accuracy", -1.0)),
		"age_s": _age_seconds(fix),
		"source": provider_name(),
	}


func _age_seconds(fix: Dictionary) -> float:
	if not fix.has("time"):
		return -1.0
	return maxf(0.0, (Time.get_unix_time_from_system() * 1000.0 - float(fix["time"])) / 1000.0)