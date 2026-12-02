extends Node
## Schema drift check: the JSON Schemas in content/schema/ are what a story author reads, and the
## rules in engine/story/ are what a phone enforces. Two lists written by hand drift, so this tool
## fails the moment they disagree (ADR-0003, ADR-0008, ADR-0014).
##
## It also proves the schemas are not wishful: every bundled story and every download fixture is
## run through the real validator, so a schema that describes a story the engine would refuse fails here.
##
## Run with: tools/run_checks.sh

const SCHEMA_DIR := "res://content/schema"

var failures: PackedStringArray = []
var passed := 0


func _ready() -> void:
	var story_schema := _read_json("%s/story.schema.json" % SCHEMA_DIR)
	var manifest_schema := _read_json("%s/manifest.schema.json" % SCHEMA_DIR)
	var catalog_schema := _read_json("%s/catalog.schema.json" % SCHEMA_DIR)

	if not story_schema.is_empty():
		_check_story_schema(story_schema)
	if not manifest_schema.is_empty():
		_check_manifest_schema(manifest_schema)
	if not catalog_schema.is_empty():
		_check_catalog_schema(catalog_schema)

	_check_bundled_content()
	_check_download_fixtures()

	_report()


# --- story.schema.json ----------------------------------------------------------------------

func _check_story_schema(schema: Dictionary) -> void:
	var drift: Dictionary = schema.get("x-escape-tours", {}) as Dictionary
	var step_def: Dictionary = _dict_at(schema, ["$defs", "step"]) as Dictionary
	var step_properties: Dictionary = step_def.get("properties", {}) as Dictionary
	var requires_def: Dictionary = step_properties.get("requires", {}) as Dictionary
	var requires_properties: Dictionary = requires_def.get("properties", {}) as Dictionary
	var verify_properties: Dictionary = _dict_at(step_properties, ["verify", "properties"]) as Dictionary
	var puzzle_properties: Dictionary = _dict_at(step_properties, ["puzzle", "properties"]) as Dictionary

	_compare("story schema requires the same top-level fields as StoryValidator",
		_list(schema.get("required", [])), StoryValidator.REQUIRED_TOP_LEVEL)
	_compare("story schema allows the same top-level fields as StoryValidator",
		_keys(schema.get("properties", {})), StoryValidator.ALLOWED_TOP_LEVEL)
	_compare("story schema lists the same step fields as StoryValidator",
		_keys(step_properties), StoryValidator.ALLOWED_STEP_KEYS)
	_compare("story schema lists the same step kinds as StoryStep",
		_list(_dict_at(step_properties, ["kind", "enum"])), StoryStep.KNOWN_KINDS)
	_compare("story schema lists the same verify methods as AnswerChecker",
		_list(_dict_at(verify_properties, ["method", "enum"])), AnswerChecker.METHODS)
	_compare("story schema lists the same puzzle types as PuzzleRegistry",
		_list(_dict_at(puzzle_properties, ["type", "enum"])), PuzzleRegistry.kinds())
	_compare("story schema lists the same requirements as StoryConditions",
		_keys(requires_properties), StoryConditions.KNOWN_RULES)
	_compare("story schema names the same sensor rules as StoryConditions",
		_list(drift.get("sensor_rules", [])), StoryConditions.SENSOR_RULES.keys())
	_compare("story schema supports only manual_confirm as a fallback mode",
		_list([str(_dict_at(step_properties, ["fallback", "properties", "mode", "const"]))]),
		[String(StoryRuntime.FALLBACK_MODE_MANUAL_CONFIRM)])
	_compare("story schema supports the same schema versions as StoryLoader",
		_list(_dict_at(schema.get("properties", {}), ["schema_version", "enum"])),
		StoryLoader.SUPPORTED_SCHEMA_VERSIONS)

	_equal("story schema publishes the story id rule the store uses",
		String(drift.get("story_id_pattern", "")), LocalStoryStore.STORY_ID_PATTERN)
	_equal("story schema publishes the story id length the store uses",
		str(int(drift.get("max_story_id_length", 0))), str(LocalStoryStore.MAX_ID_LENGTH))
	_equal("story schema names the terminal step the loader implies",
		String(drift.get("terminal_step_id", "")), StoryLoader.TERMINAL_STEP_ID)
	_equal("story schema publishes the app version rule AppVersion uses",
		String(drift.get("app_version_pattern", "")), AppVersion.PATTERN)
	_equal("story schema's min_app_version field uses that same pattern",
		String(_dict_at(schema.get("properties", {}), ["min_app_version", "pattern"])), AppVersion.PATTERN)

	# The drift block is a copy authors read, so it has to agree with the schema it sits in too.
	_compare("story schema drift block agrees with its own required fields",
		_list(drift.get("required_top_level", [])), _list(schema.get("required", [])))
	_compare("story schema drift block agrees with its own step kinds",
		_list(drift.get("step_kinds", [])), _list(_dict_at(step_properties, ["kind", "enum"])))
	_compare("story schema drift block agrees with its own requirements",
		_list(drift.get("require_rules", [])), _keys(requires_properties))
	_compare("story schema drift block agrees with its own verify methods",
		_list(drift.get("verify_methods", [])), _list(_dict_at(verify_properties, ["method", "enum"])))

	# A rule an author invents is the mistake this guard exists for: the schema refuses names the
	# engine does not know, and the engine refuses them too (tests/engine_checks.gd proves that half).
	for invented: String in ["sensor", "last_result", "gps", "steps"]:
		_check("story schema rejects the invented requirement '%s'" % invented,
			not requires_properties.has(invented) and not _list(drift.get("require_rules", [])).has(invented))
	_check("a requires block in the story schema allows no unknown keys",
		bool(requires_def.get("additionalProperties", true)) == false, str(requires_def.get("additionalProperties")))


# --- manifest.schema.json -------------------------------------------------------------------

func _check_manifest_schema(schema: Dictionary) -> void:
	var drift: Dictionary = schema.get("x-escape-tours", {}) as Dictionary
	_compare("manifest schema requires the fields the browser reads",
		_list(schema.get("required", [])), PackedStringArray(["schema_version", "story_id", "version"]))
	_compare("manifest schema drift block agrees with its own required fields",
		_list(drift.get("required_fields", [])), _list(schema.get("required", [])))
	_equal("manifest schema publishes the story id rule the store uses",
		String(drift.get("story_id_pattern", "")), LocalStoryStore.STORY_ID_PATTERN)
	_equal("manifest schema names the manifest file the loader reads",
		String(drift.get("manifest_file_name", "")), StoryLoader.MANIFEST_FILE_NAME)
	_check("manifest schema documents the fallback promise a sensor gate needs",
		String(drift.get("rule", "")).contains("fallback"), String(drift.get("rule", "")))


# --- catalog.schema.json --------------------------------------------------------------------

func _check_catalog_schema(schema: Dictionary) -> void:
	var drift: Dictionary = schema.get("x-escape-tours", {}) as Dictionary
	var entry: Dictionary = _dict_at(schema, ["$defs", "entry"]) as Dictionary
	var entry_properties: Dictionary = entry.get("properties", {}) as Dictionary

	_compare("catalog schema requires the same remote fields as Catalog",
		_list(drift.get("required_remote_fields", [])), Catalog.REQUIRED_REMOTE_FIELDS)
	_compare("catalog schema offers the same pack types as Catalog",
		_list(drift.get("pack_kinds", [])), Catalog.PACK_KINDS)
	_compare("catalog schema offers the same pack extensions as StoryPack",
		_list(drift.get("pack_extensions", [])), StoryPack.SUPPORTED_PACK_EXTENSIONS)
	_equal("catalog schema publishes the story id rule the store uses",
		String(drift.get("story_id_pattern", "")), LocalStoryStore.STORY_ID_PATTERN)

	var digest_body := Checksum.DIGEST_PATTERN.trim_prefix("^").trim_suffix("$")
	_equal("catalog schema publishes the checksum rule Checksum uses",
		String(drift.get("checksum_pattern", "")), "^(%s)?$" % digest_body)
	_equal("catalog schema names the installed folder the store writes to",
		String(drift.get("installed_dir", "")), LocalStoryStore.ROOT_DIR)
	_equal("catalog schema names the installed pack folder a verified .pck moves to",
		String(drift.get("installed_pack_dir", "")), LocalStoryStore.PACK_DIR)
	_equal("catalog schema names the download scratch folder Catalog clears",
		String(drift.get("scratch_dir", "")), Catalog.SCRATCH_ROOT)

	_check("catalog schema documents a checksum for every downloaded story.json",
		String(_dict_at(entry_properties, ["checksum_sha256", "description"])).contains("refused"),
		str(entry_properties.get("checksum_sha256", "")))
	_equal("catalog schema publishes the app version rule AppVersion uses",
		String(drift.get("app_version_pattern", "")), AppVersion.PATTERN)
	_equal("catalog schema's min_app_version field uses that same pattern",
		String(_dict_at(entry_properties, ["min_app_version", "pattern"])), AppVersion.PATTERN)
	_check("AppVersion accepts only the version shape the catalog schema publishes",
		AppVersion.is_valid("0.1.0") and AppVersion.is_valid("10.2.30")
		and not AppVersion.is_valid("1.0") and not AppVersion.is_valid("1.0-alpha")
		and not AppVersion.is_valid(""), str(AppVersion.PATTERN))
	_check("the catalog schema says a too-new story is refused before it is fetched",
		"; ".join(_list(drift.get("rules", []))).contains("min_app_version"), str(drift.get("rules")))
	_check("this build can read the bundled stories' min_app_version",
		AppVersion.is_valid(AppVersion.current()), AppVersion.current())
	_check("catalog schema says a files pack carries JSON only",
		"; ".join(_list(drift.get("rules", []))).contains("JSON only"), str(drift.get("rules")))
	_check("catalog schema says a refusal is reported instead of half-installed",
		"; ".join(_list(drift.get("rules", []))).contains("reported"), str(drift.get("rules")))


# --- The content the project actually ships -------------------------------------------------

func _check_bundled_content() -> void:
	var ids := StoryLoader.bundled_story_ids()
	_check("there is bundled story content to check", not ids.is_empty(), str(ids))
	for story_id: String in ids:
		var loaded := StoryLoader.load_bundled(story_id, "en", AppVersion.current())
		_check("bundled story '%s' validates" % story_id,
			bool(loaded["ok"]), "; ".join(loaded["errors"] as PackedStringArray))
		for warning: String in (loaded["warnings"] as PackedStringArray):
			print("note  [schema] %s: %s" % [story_id, warning])

		var manifest := Catalog.manifest_for(story_id)
		_check("bundled story '%s' has a manifest" % story_id, not manifest.is_empty())
		for field: String in ["schema_version", "story_id", "version"]:
			_check("bundled manifest for '%s' has '%s'" % [story_id, field],
				manifest.has(field), str(manifest.keys()))
		_check("bundled manifest for '%s' names the story it belongs to" % story_id,
			String(manifest.get("story_id", "")) == story_id, String(manifest.get("story_id", "")))

	Catalog.refresh()
	var reasons: PackedStringArray = []
	for record: Dictionary in Catalog.rejected_entries():
		reasons.append("%s: %s" % [String(record.get("id", "")), String(record.get("reason", ""))])
	_check("the bundled catalog has no entry the store would refuse",
		Catalog.rejected_entries().is_empty(), "; ".join(reasons))
	_check("a bundled story is not offered as a download",
		Catalog.entry_problem("harbour_windows").contains("needs no download"),
		Catalog.entry_problem("harbour_windows"))


# --- The download fixtures the schemas describe ---------------------------------------------

func _check_download_fixtures() -> void:
	var valid := StoryLoader.load_from_dir("res://tests/fixtures/valid/minimal", "en", AppVersion.current())
	_check("the valid install fixture validates",
		bool(valid["ok"]), "; ".join(valid["errors"] as PackedStringArray))

	var broken := StoryLoader.load_from_dir("res://tests/fixtures/invalid/no_fallback", "en", AppVersion.current())
	var joined := "; ".join(broken["errors"] as PackedStringArray)
	_check("the invalid install fixture is refused", not bool(broken["ok"]), joined)
	_check("...because a sensor gate has no fallback",
		joined.contains("capability") and joined.contains("fallback"), joined)

	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://tests/fixtures/remote/catalog.json"))
	_check("the download fixture catalog parses", parsed is Dictionary)
	if not (parsed is Dictionary):
		return

	var entries: Array = (parsed as Dictionary).get("stories", []) as Array
	_check("the download fixture catalog lists stories", not entries.is_empty())
	var ids: PackedStringArray = []
	for raw: Variant in entries:
		ids.append(String((raw as Dictionary).get("id", "")))
	_check("the download fixture includes an id that is not a folder name", ids.has("../evil"), str(ids))

	for raw: Variant in entries:
		var entry: Dictionary = raw as Dictionary
		var story_id := String(entry.get("id", ""))
		if entry.has("checksum_sha256"):
			var digest := String(entry.get("checksum_sha256", ""))
			_check("fixture entry '%s' publishes a digest Checksum accepts" % story_id,
				Checksum.is_valid_digest(digest), digest)
		var unsafe_count := 0
		for relative: Variant in (entry.get("files", []) as Array):
			var path := String(relative)
			var unsafe := not StoryPack.is_safe_relative_path(path)
			if not unsafe:
				_check("fixture entry '%s' file '%s' is a safe relative path" % [story_id, path], true)
				continue
			# fixture_bad_path exists to prove an unsafe file list is refused, so it is the one
			# entry that is allowed to list a path that climbs out of the folder.
			unsafe_count += 1
			_check("fixture entry '%s' file '%s' is the unsafe path its fixture exists to test" % [story_id, path],
				story_id == "fixture_bad_path", path)
		if story_id == "fixture_bad_path":
			_check("the unsafe-path fixture still lists an unsafe path", unsafe_count > 0, str(entry.get("files", [])))


# --- Helpers --------------------------------------------------------------------------------

func _check(label: String, condition: bool, detail: String = "") -> bool:
	if condition:
		passed += 1
		print("ok    [schema] %s" % label)
		return true
	var line := label
	if not detail.is_empty():
		line = "%s (%s)" % [label, detail]
	failures.append(line)
	print("FAIL  [schema] %s" % line)
	return false


func _equal(label: String, schema_value: String, code_value: String) -> bool:
	return _check(label, schema_value == code_value, "schema says '%s', code says '%s'" % [schema_value, code_value])


## Compares a list a schema publishes with the list the code actually uses, in any order.
func _compare(label: String, schema_values: PackedStringArray, code_values: Variant) -> bool:
	var code := _list(code_values)
	return _check(label, schema_values == code, "schema %s vs code %s" % [str(schema_values), str(code)])


func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		_check("schema file exists: %s" % path, false)
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not (parsed is Dictionary):
		_check("schema parses as a JSON object: %s" % path, false)
		return {}
	print("note  [schema] reading %s" % path)
	return parsed as Dictionary


## Walks a schema by key path and answers whatever is there - a Dictionary, an Array, a String.
func _dict_at(value: Variant, path: Array[String]) -> Variant:
	var current: Variant = value
	for key: String in path:
		if not (current is Dictionary):
			return null
		current = (current as Dictionary).get(key, null)
		if current == null:
			return null
	return current


func _list(value: Variant) -> PackedStringArray:
	var out: PackedStringArray = []
	if value is PackedStringArray:
		for entry: String in (value as PackedStringArray):
			out.append(entry)
	elif value is Array:
		for entry: Variant in (value as Array):
			out.append(_scalar(entry))
	out.sort()
	return out


## JSON reads 1 as 1.0, so an integral number is compared as the integer the code uses.
func _scalar(value: Variant) -> String:
	if value is float:
		var number := float(value)
		if number == floor(number):
			return str(int(number))
	return str(value)


func _keys(value: Variant) -> PackedStringArray:
	var out: PackedStringArray = []
	if value is Dictionary:
		for key: String in (value as Dictionary):
			out.append(key)
	out.sort()
	return out


func _report() -> void:
	if failures.is_empty():
		print("SCHEMA LINT OK (%d checks)" % passed)
		get_tree().quit(0)
		return
	print("SCHEMA LINT FAILED (%d of %d checks)" % [failures.size(), passed + failures.size()])
	for line: String in failures:
		print("  - %s" % line)
	Log.save_to_file()
	get_tree().quit(1)