class_name StoryLoader
extends RefCounted
## Reads a story folder (story.json + manifest.json + text/<locale>.json) into a Story.
##
## Story JSON is read as raw text with FileAccess + JSON.parse_string, never with
## `load()`: these files are authored outside Godot, they are not imported resources, and
## JSON.parse_string gives one clean failure point for a hand-edited file.
##
## Note for exports: JSON files are non-resource files and Godot does not package them by
## default. Each export preset must include `content/**/*.json` under
## Resources -> Filters -> Include. tools/story_lint.gd checks that guard is present.

const SUPPORTED_SCHEMA_VERSIONS: Array[int] = [1]
const TERMINAL_STEP_ID := "end"
const BUNDLED_ROOT := "res://content/stories"
const STORY_FILE_NAME := "story.json"
const MANIFEST_FILE_NAME := "manifest.json"
const TEXT_DIR_NAME := "text"

static var _cache: Dictionary = {}


## {"ok": bool, "story": Story, "errors": PackedStringArray, "warnings": PackedStringArray}
## `app_version` is this build's version; a story whose `min_app_version` is newer refuses to load
## (ADR-0015). Pass it from Session, which reads App.app_version(). A refused load also carries
## `needs_app_version` when that specific check is what refused it, so a screen can offer the right
## way out instead of guessing from the sentence.
static func load_bundled(story_id: String, locale: String = "en", app_version: String = "") -> Dictionary:
	return load_from_dir("%s/%s" % [BUNDLED_ROOT, story_id], locale, app_version)


static func load_from_dir(story_dir: String, locale: String = "en", app_version: String = "") -> Dictionary:
	var cache_key := "%s|%s|%s" % [story_dir, locale, app_version]
	if _cache.has(cache_key):
		return _cache[cache_key]

	var result := _parse_dir(story_dir, locale, app_version)
	if bool(result["ok"]):
		_cache[cache_key] = result
	return result


static func clear_cache() -> void:
	_cache.clear()


static func bundled_story_ids() -> PackedStringArray:
	var ids: PackedStringArray = []
	var dir := DirAccess.open(BUNDLED_ROOT)
	if dir == null:
		return ids
	dir.list_dir_begin()
	var name := dir.get_next()
	while not name.is_empty():
		if dir.current_is_dir() and not name.begins_with("."):
			if FileAccess.file_exists("%s/%s/%s" % [BUNDLED_ROOT, name, STORY_FILE_NAME]):
				ids.append(name)
		name = dir.get_next()
	dir.list_dir_end()
	ids.sort()
	return ids


static func story_path(story_dir: String) -> String:
	return story_dir.path_join(STORY_FILE_NAME)


static func _parse_dir(story_dir: String, locale: String, app_version: String) -> Dictionary:
	var errors: PackedStringArray = []
	var warnings: PackedStringArray = []

	var path := story_path(story_dir)
	if not FileAccess.file_exists(path):
		return {"ok": false, "story": null, "errors": PackedStringArray(["story file not found: %s" % path]), "warnings": warnings}

	var raw_text := FileAccess.get_file_as_string(path)
	if raw_text.is_empty():
		return {"ok": false, "story": null, "errors": PackedStringArray(["story file is empty: %s" % path]), "warnings": warnings}

	var parsed: Variant = JSON.parse_string(raw_text)
	if parsed == null:
		return {
			"ok": false,
			"story": null,
			"errors": PackedStringArray(["story file is not valid JSON: %s" % path]),
			"warnings": warnings,
		}

	var dir_id := story_dir.get_file()
	var report: Dictionary = StoryValidator.validate_detailed(parsed, SUPPORTED_SCHEMA_VERSIONS, dir_id, app_version)
	for problem: String in (report["errors"] as PackedStringArray):
		errors.append(problem)
	for caution: String in (report["warnings"] as PackedStringArray):
		warnings.append(caution)

	if not errors.is_empty():
		return {
			"ok": false,
			"story": null,
			"errors": errors,
			"warnings": warnings,
			# Passed through so `Session` can tell a player what to do about the refusal rather than
			# making a screen guess from the wording (ADR-0014, OI-30).
			"needs_app_version": bool(report.get("needs_app_version", false)),
		}

	var data: Dictionary = parsed as Dictionary
	var story := Story.new()
	story.source_dir = story_dir
	story.locale = locale
	story.id = String(data["id"])
	story.title = data.get("title", story.id)
	story.schema_version = int(data["schema_version"])
	story.entry_step_id = String(data["entry"])
	story.warnings = warnings

	var chapter_index := 0
	for chapter_raw: Variant in (data["chapters"] as Array):
		var chapter := StoryChapter.from_dict(chapter_raw as Dictionary, chapter_index)
		story.chapters.append(chapter)
		for step_raw: Variant in ((chapter_raw as Dictionary).get("steps", []) as Array):
			if not (step_raw is Dictionary):
				continue
			var step: StoryStep = StoryStep.from_dict(step_raw as Dictionary, chapter.id, 0)
			step.order_in_chapter = chapter.step_ids.find(step.id)
			if story.has_step(step.id):
				continue
			story.steps[step.id] = step
		chapter_index += 1

	# The implicit terminal step means authors can always finish with "next": "end".
	if not story.has_step(TERMINAL_STEP_ID):
		var terminal := StoryStep.from_dict({"id": TERMINAL_STEP_ID, "kind": StoryStep.KIND_END}, "", 0)
		story.steps[TERMINAL_STEP_ID] = terminal

	story.texts = _load_text_table(story_dir, locale)
	story.manifest = _load_manifest(story_dir)

	for warning: String in warnings:
		Log.story_problem(story.id, warning)

	return {"ok": true, "story": story, "errors": errors, "warnings": warnings}


static func _load_manifest(story_dir: String) -> Dictionary:
	var path := story_dir.path_join(MANIFEST_FILE_NAME)
	if not FileAccess.file_exists(path):
		push_warning("Story '%s' has no %s; assuming defaults" % [story_dir.get_file(), MANIFEST_FILE_NAME])
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not (parsed is Dictionary):
		push_warning("Story '%s' manifest is not a JSON object" % story_dir.get_file())
		return {}
	return parsed as Dictionary


## Base locale (en) is loaded first so a partial translation still reads completely.
static func _load_text_table(story_dir: String, locale: String) -> Dictionary:
	var texts: Dictionary = {}
	if locale != "en":
		texts.merge(_read_text_file(story_dir, "en"))
	texts.merge(_read_text_file(story_dir, locale), true)
	return texts


static func _read_text_file(story_dir: String, locale: String) -> Dictionary:
	var path := "%s/%s/%s.json" % [story_dir, TEXT_DIR_NAME, locale]
	if not FileAccess.file_exists(path):
		push_warning("Story '%s' has no text table for locale '%s'" % [story_dir.get_file(), locale])
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not (parsed is Dictionary):
		push_warning("Story '%s' text table for '%s' is not a JSON object" % [story_dir.get_file(), locale])
		return {}
	return parsed as Dictionary