class_name SensorProvider
extends RefCounted
## Interface every sensor provider implements (mock, engine built-in, Android, iOS).
##
## Providers are deliberately dumb: they report raw readings and never know about
## stories, targets or puzzles. platform/sensors/sensor_service.gd composes them and
## platform/geo turns readings into gameplay answers.
##
## Returning `{"ok": false}` with a `reason` is always preferred over crashing or
## returning invented data, because a wrong GPS reading silently breaks a clue.

enum Permission { UNSUPPORTED, UNDETERMINED, GRANTED, DENIED }


func provider_name() -> String:
	return "base"


func supports(cap: String) -> bool:
	return false


func permission_state(cap: String) -> int:
	return Permission.UNSUPPORTED


## Requests the OS permission for a capability. Returns a Permission value, not an Error.
func request_permission(cap: String) -> int:
	return Permission.UNSUPPORTED


## {"ok": bool, "latitude": float, "longitude": float, "accuracy_m": float, "age_s": float, "source": String}
func location() -> Dictionary:
	return {"ok": false, "reason": "%s has no location reading" % provider_name()}


## Device heading in degrees clockwise from magnetic north.
func heading() -> Dictionary:
	return {"ok": false, "reason": "%s has no heading reading" % provider_name()}


func tilt() -> Dictionary:
	return {"ok": false, "reason": "%s has no tilt reading" % provider_name()}


func steps() -> Dictionary:
	return {"ok": false, "reason": "%s has no step counter" % provider_name()}


## {"ok": bool, "path": String, "simulated": bool, "reason": String}
func capture_photo(target_dir: String) -> Dictionary:
	return {"ok": false, "reason": "%s cannot capture photos" % provider_name()}