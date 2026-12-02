class_name GodotBuiltinSensorProvider
extends SensorProvider
## The motion sensors Godot ships with: compass, accelerometer, gyroscope, device orientation.
##
## Notably absent from the engine: geolocation. There is no GPS API in the `Input`
## singleton on any platform, which is why Android needs a plugin (AAR packaged as an
## EditorExportPlugin, gradle build enabled) and iOS needs a `.gdip` plugin under
## res://ios/plugins/. See docs/sensors_and_permissions.md.
##
## The getters are platform gated and their exact availability differs between engine
## builds, so every call here is probed with has_method() rather than assumed.

func provider_name() -> String:
	return "engine_builtin"


func supports(cap: String) -> bool:
	match cap:
		"compass":
			return Input.has_method("get_compass")
		"tilt":
			return Input.has_method("get_accelerometer") or Input.has_method("get_device_orientation")
		_:
			return false


func permission_state(cap: String) -> int:
	# Motion sensors need no runtime permission on Android or iOS.
	return Permission.GRANTED if supports(cap) else Permission.UNSUPPORTED


func request_permission(cap: String) -> int:
	return permission_state(cap)


func heading() -> Dictionary:
	if not Input.has_method("get_compass"):
		return {"ok": false, "reason": "no compass on this platform"}
	return {"ok": true, "degrees": float(Input.call("get_compass")), "source": provider_name()}


func tilt() -> Dictionary:
	if Input.has_method("get_accelerometer"):
		return {"ok": true, "value": Input.call("get_accelerometer"), "source": provider_name()}
	if Input.has_method("get_gyroscope"):
		return {"ok": true, "value": Input.call("get_gyroscope"), "source": provider_name()}
	return {"ok": false, "reason": "no motion sensor on this platform"}


## Convenience reading used by tilt puzzles to decide "phone is held upright".
func device_orientation() -> Dictionary:
	if not Input.has_method("get_device_orientation"):
		return {"ok": false, "reason": "no device orientation on this platform"}
	return {"ok": true, "orientation": int(Input.call("get_device_orientation")), "source": provider_name()}