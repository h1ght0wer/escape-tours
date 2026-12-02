class_name TargetRegistry
extends RefCounted
## Registry of real-world places a story can point at (res://content/targets/real_world_targets.json).
##
## Story JSON refers to targets by id only (`"target": "custom_house"`), so a story can
## be rewritten for a different city without the client changing, and a story author
## never has to know coordinate maths.

const SOURCE_PATH := "res://content/targets/real_world_targets.json"

static var _targets: Dictionary = {}
static var _loaded := false


static func targets() -> Dictionary:
	if not _loaded:
		reload()
	return _targets


static func reload() -> bool:
	_targets.clear()
	_loaded = true

	if not FileAccess.file_exists(SOURCE_PATH):
		push_warning("Target registry missing at %s" % SOURCE_PATH)
		return false

	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(SOURCE_PATH))
	if not (parsed is Dictionary):
		push_warning("Target registry is not a JSON object: %s" % SOURCE_PATH)
		return false

	var raw: Variant = (parsed as Dictionary).get("targets", {})
	if not (raw is Dictionary):
		push_warning("Target registry 'targets' must be an object keyed by target id")
		return false

	for id: String in raw:
		var entry: Variant = raw[id]
		if not (entry is Dictionary):
			push_warning("Target '%s' is not an object and was skipped" % id)
			continue
		var target: Dictionary = entry
		if not target.has("latitude") or not target.has("longitude"):
			push_warning("Target '%s' has no latitude/longitude and was skipped" % id)
			continue
		target["id"] = id
		target["radius_m"] = float(target.get("radius_m", 50.0))
		_targets[id] = target
	return true


static func has_target(id: String) -> bool:
	return targets().has(id)


static func get_target(id: String) -> Dictionary:
	return targets().get(id, {})


static func label(id: String) -> String:
	var target := get_target(id)
	if target.is_empty():
		return id
	return String(target.get("label", id))


static func radius_m(id: String, fallback: float = 50.0) -> float:
	var target := get_target(id)
	if target.is_empty():
		return fallback
	return float(target.get("radius_m", fallback))


static func known_ids() -> PackedStringArray:
	var ids: PackedStringArray = []
	for id: String in targets():
		ids.append(id)
	ids.sort()
	return ids