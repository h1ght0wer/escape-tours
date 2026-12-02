class_name StoryValidator
extends RefCounted
## Structural validation of a story JSON file.
##
## Stories are hand-authored outside Godot, so every mistake must be reported as a
## readable sentence pointing at a step id — either by tools/story_lint.gd in CI or by
## story_loader.gd at load time. A story that references a step which does not exist, or
## a puzzle type the client does not implement, must never reach a player's phone.

const REQUIRED_TOP_LEVEL: Array[String] = ["schema_version", "id", "entry", "chapters"]
const ALLOWED_TOP_LEVEL: Array[String] = [
	"schema_version", "id", "title", "entry", "chapters", "min_app_version", "notes",
]
const ALLOWED_STEP_KEYS: Array[String] = [
	"id", "kind", "puzzle", "text_id", "next", "requires", "fallback",
	"hints", "verify", "success", "fail", "clue", "actions",
]
const TERMINAL_STEP_ID := "end"


## Convenience wrapper: errors only.
static func validate(data: Variant, supported_schema_versions: Array, story_dir_id: String = "", app_version: String = "") -> PackedStringArray:
	return validate_detailed(data, supported_schema_versions, story_dir_id, app_version)["errors"]


static func validate_detailed(data: Variant, supported_schema_versions: Array, story_dir_id: String = "", app_version: String = "") -> Dictionary:
	var errors: PackedStringArray = []
	var warnings: PackedStringArray = []
	# Separated from the reason text because a screen has to know which refusal it is showing: a story
	# that needs a newer app is not a story that could be downloaded (ADR-0014, OI-30).
	var needs_app_version := false

	if not (data is Dictionary):
		return {"errors": PackedStringArray(["story file must contain a JSON object"]), "warnings": warnings, "needs_app_version": false}

	var story: Dictionary = data
	for key: String in REQUIRED_TOP_LEVEL:
		if not story.has(key):
			errors.append("missing required top-level field '%s'" % key)
	for key: String in story:
		if not ALLOWED_TOP_LEVEL.has(key):
			warnings.append("unknown top-level field '%s' (ignored by the client)" % key)

	if not errors.is_empty():
		return {"errors": errors, "warnings": warnings}

	var schema_version := int(story["schema_version"])
	if not supported_schema_versions.has(schema_version):
		errors.append("schema_version %d is not supported by this build (supported: %s)" % [
			schema_version, _join(supported_schema_versions)
		])

	# `min_app_version` is how a story says "this build is too old to play me" (ADR-0015). It is
	# checked here rather than in story_store so a bundled story, an installed one and a downloaded one
	# all refuse the same way, and so the refusal arrives as a reason a screen can show.
	if story.has("min_app_version"):
		var needed := String(story["min_app_version"])
		if not AppVersion.is_valid(needed):
			errors.append("min_app_version '%s' is not a version like 0.1.0" % needed)
		elif not app_version.is_empty() and not AppVersion.at_least(app_version, needed):
			needs_app_version = true
			errors.append("story needs app version %s; this app is %s - update the app" % [
				needed, app_version
			])

	var story_id := String(story["id"])
	if story_id.is_empty():
		errors.append("'id' must not be empty")
	if not story_dir_id.is_empty() and story_id != story_dir_id:
		warnings.append("story id '%s' does not match its folder name '%s'" % [story_id, story_dir_id])

	var chapters: Variant = story["chapters"]
	if not (chapters is Array):
		errors.append("'chapters' must be an array")
		return {"errors": errors, "warnings": warnings, "needs_app_version": needs_app_version}
	if (chapters as Array).is_empty():
		errors.append("'chapters' must contain at least one chapter")

	var step_ids: Dictionary = {}
	var step_dicts: Array[Dictionary] = []
	var chapter_ids: Dictionary = {}

	for chapter_index in (chapters as Array).size():
		var chapter_raw: Variant = (chapters as Array)[chapter_index]
		if not (chapter_raw is Dictionary):
			errors.append("chapter %d is not an object" % chapter_index)
			continue
		var chapter: Dictionary = chapter_raw
		var chapter_id := String(chapter.get("id", ""))
		if chapter_id.is_empty():
			errors.append("chapter %d has no id" % chapter_index)
			chapter_id = "chapter_%d" % chapter_index
		if chapter_ids.has(chapter_id):
			errors.append("duplicate chapter id '%s'" % chapter_id)
		chapter_ids[chapter_id] = true

		var steps: Variant = chapter.get("steps", null)
		if not (steps is Array):
			errors.append("chapter '%s' has no 'steps' array" % chapter_id)
			continue
		if (steps as Array).is_empty():
			warnings.append("chapter '%s' has no steps" % chapter_id)
		for step_index in (steps as Array).size():
			var step_raw: Variant = (steps as Array)[step_index]
			if not (step_raw is Dictionary):
				errors.append("chapter '%s' step %d is not an object" % [chapter_id, step_index])
				continue
			var step: Dictionary = step_raw
			var step_id := String(step.get("id", ""))
			if step_id.is_empty():
				errors.append("chapter '%s' step %d has no id" % [chapter_id, step_index])
				continue
			if step_ids.has(step_id):
				errors.append("duplicate step id '%s' (step ids must be unique across the whole story)" % step_id)
				continue
			step_ids[step_id] = true
			step_dicts.append(step)
			_validate_step(step, chapter_id, errors, warnings)

	# Forward references are checked once every id is known.
	for step: Dictionary in step_dicts:
		var step_id := String(step.get("id", ""))
		for field: String in ["next", "success", "fail"]:
			var target := _next_target(step, field)
			if target.is_empty():
				continue
			if target != TERMINAL_STEP_ID and not step_ids.has(target):
				errors.append("step '%s' field '%s' points at unknown step '%s'" % [step_id, field, target])
			if target == step_id and field == "next":
				errors.append("step '%s' points at itself via 'next' (infinite loop)" % step_id)

	var entry_id := String(story.get("entry", ""))
	if entry_id == TERMINAL_STEP_ID:
		errors.append("'entry' cannot be the terminal step")
	elif not step_ids.has(entry_id):
		errors.append("'entry' points at unknown step '%s'" % entry_id)

	if errors.is_empty() and not entry_id.is_empty():
		var unreachable := _unreachable_steps(entry_id, step_ids, step_dicts)
		for step_id: String in unreachable:
			warnings.append("step '%s' cannot be reached from the entry step" % step_id)

	return {"errors": errors, "warnings": warnings, "needs_app_version": needs_app_version}


static func _validate_step(step: Dictionary, chapter_id: String, errors: PackedStringArray, warnings: PackedStringArray) -> void:
	var step_id := String(step.get("id", ""))
	var where := "chapter '%s' step '%s'" % [chapter_id, step_id]
	var fallback: Variant = step.get("fallback", {})
	var has_fallback: bool = fallback is Dictionary and not (fallback as Dictionary).is_empty()

	for key: String in step:
		if not ALLOWED_STEP_KEYS.has(key):
			warnings.append("%s has an unknown field '%s' (ignored by the client)" % [where, key])

	var known_kinds: Array = StoryStep.KNOWN_KINDS
	var kind := String(step.get("kind", ""))
	if not known_kinds.has(kind):
		errors.append("%s has unsupported kind '%s' (supported: %s)" % [where, kind, ", ".join(known_kinds)])
		return

	if kind == StoryStep.KIND_PUZZLE:
		var puzzle: Variant = step.get("puzzle", null)
		if not (puzzle is Dictionary):
			errors.append("%s is a puzzle step but has no 'puzzle' object" % where)
		else:
			var puzzle_type := String((puzzle as Dictionary).get("type", ""))
			if puzzle_type.is_empty():
				errors.append("%s puzzle object has no 'type'" % where)
			elif not PuzzleRegistry.is_known(puzzle_type):
				errors.append("%s uses puzzle type '%s' which this build does not implement (available: %s)" % [
					where, puzzle_type, ", ".join(PuzzleRegistry.kinds())
				])
		var verify: Variant = step.get("verify", null)
		if not (verify is Dictionary):
			errors.append("%s is a puzzle step but has no 'verify' object" % where)
		else:
			var verify_dict: Dictionary = verify as Dictionary
			var method := String(verify_dict.get("method", ""))
			if not AnswerChecker.is_known_method(method):
				errors.append("%s uses verify method '%s' which is not supported (supported: %s)" % [
					where, method, ", ".join(AnswerChecker.METHODS)
				])
			if method == "range" and not verify_dict.has("min") and not verify_dict.has("max"):
				errors.append("%s uses 'range' but declares neither min nor max" % where)
			if method == "sequence" and not (verify_dict.get("expected", null) is Array):
				errors.append("%s uses 'sequence' but 'expected' is not an array" % where)
			if method == "choice" and not (verify_dict.get("options", null) is Array):
				errors.append("%s uses 'choice' but 'options' is not an array" % where)

	if kind == StoryStep.KIND_NARRATIVE and String(step.get("text_id", "")).is_empty() \
			and String(step.get("next", "")).is_empty():
		warnings.append("%s is a narrative step with neither text_id nor next" % where)

	var requires: Variant = step.get("requires", {})
	var sensor_rules: PackedStringArray = []
	if requires is Dictionary:
		var allowed: Array = StoryConditions.KNOWN_RULES
		for key: String in (requires as Dictionary):
			if not allowed.has(key):
				errors.append("%s has unsupported requirement '%s' (supported: %s)" % [
					where, key, ", ".join(allowed)
				])
			if StoryConditions.is_sensor_rule(key):
				sensor_rules.append(key)
			if key == "inside_radius":
				var spec: Variant = (requires as Dictionary)[key]
				if not (spec is Dictionary) or String((spec as Dictionary).get("target", "")).is_empty():
					errors.append("%s requires inside_radius with a target" % where)
				elif not TargetRegistry.has_target(String((spec as Dictionary).get("target", ""))):
					errors.append("%s requires an unknown target '%s' (known: %s)" % [
						where, String((spec as Dictionary).get("target", "")), ", ".join(TargetRegistry.known_ids())
					])
	else:
		warnings.append("%s 'requires' is not an object and will be ignored" % where)

	# The rule that used to live in tools/story_lint.gd for location gates only, now owned by
	# the validator so CI and a phone refuse the same story (ADR-0008). An author who wants a
	# gate nobody can walk past gates on flags, items or time_of_day - rules a phone can always
	# answer - not on a sensor it may be refused permission to use.
	if not sensor_rules.is_empty() and not has_fallback:
		errors.append("%s gates on %s, which a device may not be able to measure, and declares no fallback" % [
			where, ", ".join(sensor_rules)
		])

	var hints: Variant = step.get("hints", [])
	if hints is Array:
		for hint_index in (hints as Array).size():
			var hint: Variant = (hints as Array)[hint_index]
			if not (hint is Dictionary):
				errors.append("%s hint %d is not an object" % [where, hint_index])
			elif String((hint as Dictionary).get("text_id", "")).is_empty():
				errors.append("%s hint %d has no text_id" % [where, hint_index])

	if has_fallback:
		var mode := String((fallback as Dictionary).get("mode", ""))
		if mode != StoryRuntime.FALLBACK_MODE_MANUAL_CONFIRM:
			errors.append("%s fallback mode '%s' is not supported (supported: %s)" % [
				where, mode, StoryRuntime.FALLBACK_MODE_MANUAL_CONFIRM
			])


static func _next_target(step: Dictionary, field: String) -> String:
	if field == "next":
		return String(step.get("next", ""))
	var value: Variant = step.get(field, {})
	if value is Dictionary:
		return String((value as Dictionary).get("next", ""))
	return ""


static func _unreachable_steps(entry_id: String, step_ids: Dictionary, step_dicts: Array[Dictionary]) -> PackedStringArray:
	var reachable: Dictionary = {entry_id: true, TERMINAL_STEP_ID: true}
	var queue: Array[String] = [entry_id]
	while not queue.is_empty():
		var current_id: String = queue.pop_front()
		for step: Dictionary in step_dicts:
			if String(step.get("id", "")) != current_id:
				continue
			for field: String in ["next", "success", "fail"]:
				var target := _next_target(step, field)
				if target.is_empty() or reachable.has(target) or not step_ids.has(target):
					continue
				reachable[target] = true
				queue.append(target)
			break

	var unreachable: PackedStringArray = []
	for step_id: String in step_ids:
		if not reachable.has(step_id):
			unreachable.append(step_id)
	return unreachable


static func _join(values: Array) -> String:
	var parts: PackedStringArray = []
	for value: Variant in values:
		parts.append(str(value))
	return ", ".join(parts)