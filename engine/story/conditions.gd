class_name StoryConditions
extends RefCounted
## Evaluates a step's `"requires"` block against current flags, items and device data.
##
## The important distinction is between `unmet` (the group has not done it yet, try
## again) and `unavailable` (this device cannot answer the question at all). Only the
## second one triggers a step's `"fallback"`, which is what keeps cross-platform play
## possible without branching the story JSON per device.

const KNOWN_RULES: Array[String] = [
	"always", "flags", "items", "inside_radius", "capability", "steps_at_least", "time_of_day",
]

## The subset of KNOWN_RULES a device may not be able to answer at all: no location permission,
## no GPS indoors, no step counter, no camera. A gate built on one of these needs an authored
## "fallback" or the story has a wall no group can get past, so StoryValidator rejects the
## combination (ADR-0008) and content/schema/story.schema.json lists the same rules.
## "capability" maps to "" because the capability it needs is named by the requirement itself.
const SENSOR_RULES: Dictionary = {
	"inside_radius": "gps",
	"steps_at_least": "steps",
	"capability": "",
}


static func is_sensor_rule(rule: String) -> bool:
	return SENSOR_RULES.has(rule)


## The capability a sensor rule depends on ("" when the rule names it itself).
static func sensor_capability(rule: String) -> String:
	return String(SENSOR_RULES.get(rule, ""))


## context: {"flags": Dictionary, "items": Array[String]}
## Returns {"ok", "unmet", "unavailable", "warnings", "gates"}
static func evaluate(requires: Dictionary, context: Dictionary) -> Dictionary:
	var unmet: PackedStringArray = []
	var unavailable: PackedStringArray = []
	var warnings: PackedStringArray = []
	var gates: Dictionary = {}

	if requires.is_empty():
		return {"ok": true, "unmet": unmet, "unavailable": unavailable, "warnings": warnings, "gates": gates}

	for key: String in requires:
		match key:
			"always":
				pass
			"flags":
				_check_flags(requires[key], context, unmet, warnings)
			"items":
				_check_items(requires[key], context, unmet, warnings)
			"inside_radius":
				_check_inside_radius(requires[key], unmet, unavailable, gates, warnings)
			"capability":
				_check_capability(requires[key], unmet, unavailable, warnings)
			"steps_at_least":
				_check_steps(requires[key], unmet, unavailable, gates, warnings)
			"time_of_day":
				_check_time_of_day(requires[key], unmet, warnings)
			_:
				warnings.append("unsupported requirement '%s' (known: %s)" % [key, ", ".join(KNOWN_RULES)])

	return {
		"ok": unmet.is_empty() and unavailable.is_empty(),
		"unmet": unmet,
		"unavailable": unavailable,
		"warnings": warnings,
		"gates": gates,
	}


static func _check_flags(value: Variant, context: Dictionary, unmet: PackedStringArray, warnings: PackedStringArray) -> void:
	if not (value is Dictionary):
		warnings.append("'flags' must be an object of {name: true/false}")
		return
	var flags: Dictionary = context.get("flags", {})
	for flag_name: String in (value as Dictionary):
		var expected: bool = bool((value as Dictionary)[flag_name])
		var actual: bool = bool(flags.get(flag_name, false))
		if actual != expected:
			unmet.append("flag '%s' should be %s" % [flag_name, expected])


static func _check_items(value: Variant, context: Dictionary, unmet: PackedStringArray, warnings: PackedStringArray) -> void:
	if not (value is Array):
		warnings.append("'items' must be an array of item ids")
		return
	var held: Array = context.get("items", [])
	for item: Variant in (value as Array):
		if not held.has(String(item)):
			unmet.append("needs item '%s'" % String(item))


static func _check_inside_radius(value: Variant, unmet: PackedStringArray, unavailable: PackedStringArray, gates: Dictionary, warnings: PackedStringArray) -> void:
	if not (value is Dictionary):
		warnings.append("'inside_radius' must be an object with target and radius_m")
		return
	var spec: Dictionary = value
	var target_id := String(spec.get("target", ""))
	if target_id.is_empty():
		warnings.append("'inside_radius' has no target")
		return
	if not TargetRegistry.has_target(target_id):
		warnings.append("'inside_radius' names an unknown target '%s'" % target_id)
		unavailable.append("unknown target '%s'" % target_id)
		return

	var radius := float(spec.get("radius_m", TargetRegistry.radius_m(target_id)))
	var result := Sensors.inside_radius(target_id, radius)
	gates[target_id] = result
	if not bool(result.get("available", false)):
		unavailable.append(String(result.get("reason", "location unavailable")))
		return
	if not bool(result.get("ok", false)):
		unmet.append("must be within %s of %s (you are %s away)" % [
			GeoMath.format_distance(radius),
			TargetRegistry.label(target_id),
			String(result.get("distance_text", "unknown distance")),
		])


static func _check_capability(value: Variant, unmet: PackedStringArray, unavailable: PackedStringArray, warnings: PackedStringArray) -> void:
	var names: Array = []
	if value is Array:
		for entry: Variant in (value as Array):
			names.append(String(entry))
	elif value is String:
		names.append(String(value))
	else:
		warnings.append("'capability' must be a capability name or an array of them")
		return
	for name: String in names:
		if not Capabilities.has_support(name):
			unavailable.append("device has no %s" % name)


static func _check_steps(value: Variant, unmet: PackedStringArray, unavailable: PackedStringArray, gates: Dictionary, warnings: PackedStringArray) -> void:
	var needed := int(AnswerChecker._to_float(value))
	var reading := Sensors.steps()
	if not bool(reading.get("ok", false)):
		unavailable.append(String(reading.get("reason", "no step counter")))
		return
	gates["steps"] = reading
	if int(reading.get("count", 0)) < needed:
		unmet.append("needs at least %d steps (so far %d)" % [needed, int(reading.get("count", 0))])


## {"from": "18:00", "to": "22:00"} — wraps past midnight, uses local device time.
static func _check_time_of_day(value: Variant, unmet: PackedStringArray, warnings: PackedStringArray) -> void:
	if not (value is Dictionary):
		warnings.append("'time_of_day' must be an object with from/to as HH:MM")
		return
	var spec: Dictionary = value
	var from_minutes := _minutes_of_day(String(spec.get("from", "00:00")))
	var to_minutes := _minutes_of_day(String(spec.get("to", "23:59")))
	if from_minutes < 0 or to_minutes < 0:
		warnings.append("'time_of_day' needs HH:MM values")
		return

	var now := Time.get_datetime_dict_from_system()
	var current := int(now["hour"]) * 60 + int(now["minute"])
	var within := false
	if from_minutes <= to_minutes:
		within = current >= from_minutes and current <= to_minutes
	else:
		within = current >= from_minutes or current <= to_minutes
	if not within:
		unmet.append("must be played between %s and %s" % [spec.get("from", ""), spec.get("to", "")])


static func _minutes_of_day(text: String) -> int:
	if not text.contains(":"):
		return -1
	var parts := text.split(":")
	if parts.size() < 2:
		return -1
	if not parts[0].is_valid_int() or not parts[1].is_valid_int():
		return -1
	var hour := clampi(int(parts[0]), 0, 23)
	var minute := clampi(int(parts[1]), 0, 59)
	return hour * 60 + minute