class_name SaveStore
extends RefCounted
## Local single-player saves: one JSON file per story under user://saves/.
##
## Group play does not rely on these (the relay holds the shared progress), but a story
## started offline must survive the app being swiped away mid-puzzle.
##
## Two rules about the files on disk (ADR-0011, OI-17):
##
## - a save names the shape it is written in (`schema_version`), and `migrate()` is the only place that
##   turns an older shape into the one this build reads. A save whose shape is *newer* than this build is
##   refused rather than loaded into a shape it does not fit;
## - a refusal never deletes (ADR-0014). An unreadable save stays on disk, and an automatic write refuses
##   to replace it, so a file that only a newer app - or a developer - can read survives. Only a deliberate
##   act removes one: `clear_save()` on a finished story, or the discard the player presses on the problem
##   screen.

const SAVE_DIR := "user://saves"

## The save shape this build writes. Raising it means adding a step to `_upgrade_to()` and keeping the
## steps below it, because a phone already holds saves written by the version it is upgrading from.
const SCHEMA_VERSION := 1

## The fields a save at `SCHEMA_VERSION` must carry, and the type each one has. A shape change adds its
## field here and to `DEFAULTS`, with a matching `_upgrade_to()` step that fills it for older files.
const SHAPE: Dictionary = {
	"schema_version": TYPE_INT,
	"story_id": TYPE_STRING,
	"saved_at": TYPE_INT,
	"state": TYPE_DICTIONARY,
	"progress": TYPE_DICTIONARY,
}

## What a field holds when an older save never wrote it. A missing field is a migration case; a field of
## the wrong type is a refusal, because that is a file that does not fit this shape at all.
const DEFAULTS: Dictionary = {
	"schema_version": 1,
	"story_id": "",
	"saved_at": 0,
	"state": {},
	"progress": {},
}

## Paths already reported as unwritable, so a blocked automatic save warns once per file instead of once
## per solved step (the reason is on the problem screen anyway).
static var _warned_paths: Dictionary = {}



static func ensure_dir() -> bool:
	var error := DirAccess.make_dir_recursive_absolute(SAVE_DIR)
	if error != OK:
		push_warning("Could not create %s (%s)" % [SAVE_DIR, error_string(error)])
		return false
	return true


static func save_path(story_id: String) -> String:
	return SAVE_DIR.path_join("%s.json" % story_id)


## Writes the save. Refuses to replace a file this build cannot read - a corrupt one, or one written by a
## newer shape - because the automatic writes happen from a pause, a focus loss or a quit, and none of
## those is a player agreeing to throw their progress away (OI-17).
static func save_progress(story_id: String, state: Dictionary, progress: Dictionary) -> bool:
	if not can_overwrite(story_id):
		return false
	if not ensure_dir():
		return false
	var payload := {
		"schema_version": SCHEMA_VERSION,
		"story_id": story_id,
		"saved_at": Time.get_unix_time_from_system(),
		"state": state,
		"progress": progress,
	}
	var file := FileAccess.open(save_path(story_id), FileAccess.WRITE)
	if file == null:
		push_warning("Could not write %s" % save_path(story_id))
		return false
	file.store_string(JSON.stringify(payload, "  "))
	return true


## True when writing this save would not destroy something this build cannot read.
static func can_overwrite(story_id: String) -> bool:
	var path := save_path(story_id)
	if not FileAccess.file_exists(path):
		return true
	var read := _read_payload(path)
	if not bool(read["ok"]):
		_warn_once(path, String(read["reason"]))
		return false
	var version := int((read["payload"] as Dictionary).get("schema_version", 0))
	if version > SCHEMA_VERSION:
		_warn_once(path, "written by a newer save shape (v%d, this build writes v%d)" % [version, SCHEMA_VERSION])
		return false
	return true


## Reads a save and answers whether this build can use it, in the shape a screen acts on:
## {ok, reason, story_id, schema_version, state, progress}. `ok: false` names what is wrong and leaves the
## file exactly where it was (ADR-0014).
static func read_save(story_id: String) -> Dictionary:
	var path := save_path(story_id)
	if not FileAccess.file_exists(path):
		return _refusal(story_id, 0, "no saved progress for '%s'" % story_id)
	var read := _read_payload(path)
	if not bool(read["ok"]):
		push_warning("Save file %s is unusable: %s" % [path, String(read["reason"])])
		return _refusal(story_id, 0, String(read["reason"]))
	var migrated := migrate(read["payload"] as Dictionary, story_id)
	if not bool(migrated["ok"]):
		push_warning("Save file %s is unusable: %s" % [path, String(migrated["reason"])])
	return migrated


## The save as the runtime wants it: the migrated payload, or {} when it is unusable. A caller that has to
## say why uses `read_save()` instead.
static func load_progress(story_id: String) -> Dictionary:
	var result := read_save(story_id)
	if not bool(result["ok"]):
		return {}
	result.erase("ok")
	result.erase("reason")
	return result



static func has_save(story_id: String) -> bool:
	return FileAccess.file_exists(save_path(story_id))


static func clear_save(story_id: String) -> void:
	if FileAccess.file_exists(save_path(story_id)):
		DirAccess.remove_absolute(save_path(story_id))


static func saved_story_ids() -> PackedStringArray:
	var ids: PackedStringArray = []
	var dir := DirAccess.open(SAVE_DIR)
	if dir == null:
		return ids
	dir.list_dir_begin()
	var entry := dir.get_next()
	while not entry.is_empty():
		if not dir.current_is_dir() and entry.get_extension() == "json":
			ids.append(entry.get_basename())
		entry = dir.get_next()
	dir.list_dir_end()
	ids.sort()
	return ids


## Turns a save written by an older shape into the shape this build reads, and refuses anything newer or
## anything whose fields do not fit. `story_id` is the id the file was opened by: a file naming a different
## story is refused rather than played under the wrong story.
static func migrate(save: Dictionary, story_id: String) -> Dictionary:
	var version := int(save.get("schema_version", 0))
	if version > SCHEMA_VERSION:
		return _refusal(
			story_id,
			version,
			"save shape v%d is newer than this app understands (it writes v%d)" % [version, SCHEMA_VERSION]
		)
	var migrated: Dictionary = save.duplicate(true)
	for step in range(version + 1, SCHEMA_VERSION + 1):
		migrated = _upgrade_to(migrated, step)
	var saved_story_id := String(migrated.get("story_id", ""))
	if not saved_story_id.is_empty() and saved_story_id != story_id:
		return _refusal(
			story_id,
			version,
			"the save at %s belongs to story '%s', not '%s'" % [save_path(story_id), saved_story_id, story_id]
		)
	migrated["story_id"] = story_id
	for field_name: String in SHAPE:
		var expected_type: int = int(SHAPE[field_name])
		if not migrated.has(field_name) or migrated[field_name] == null:
			migrated[field_name] = _default_for(field_name)
			continue
		var value: Variant = migrated[field_name]
		if expected_type == TYPE_INT and value is float:
			# JSON numbers arrive as floats in this engine, which is a shape match rather than a defect.
			migrated[field_name] = int(value)
			continue
		if typeof(value) != expected_type:
			return _refusal(
				story_id,
				version,
				"the save has '%s' as a %s where this app needs a %s" % [
					field_name,
					_type_name(typeof(value)),
					_type_name(expected_type),
				]
			)
	return {
		"ok": true,
		"reason": "",
		"story_id": story_id,
		"schema_version": int(migrated.get("schema_version", SCHEMA_VERSION)),
		"saved_at": int(migrated.get("saved_at", 0)),
		"state": migrated["state"] as Dictionary,
		"progress": migrated["progress"] as Dictionary,
	}


## One step of the migration walk, oldest first. A shape change adds its step here and raises
## `SCHEMA_VERSION`; each step must leave a save that satisfies `SHAPE` for its version.
static func _upgrade_to(save: Dictionary, to_version: int) -> Dictionary:
	match to_version:
		1:
			# v1 is the shape written today. The only older file that can exist is one written before a
			# save named its own version - this same file with `schema_version` missing - so the step names
			# the version and lets the missing-field pass above fill whatever else the shape requires.
			save["schema_version"] = 1
			return save
		_:
			return save


static func _read_payload(path: String) -> Dictionary:
	var text := FileAccess.get_file_as_string(path)
	if text.strip_edges().is_empty():
		return {"ok": false, "reason": "the file is empty", "payload": {}}
	# The instance form rather than `JSON.parse_string()`: a corrupt save is a case this app reports in its
	# own words, and this one does not add an engine error line to the log on the way (ADR-0013).
	var parser := JSON.new()
	if parser.parse(text) != OK:
		return {"ok": false, "reason": "the file is not readable JSON", "payload": {}}
	var parsed: Variant = parser.data
	if parsed == null:
		return {"ok": false, "reason": "the file is not readable JSON", "payload": {}}
	if not (parsed is Dictionary):
		return {
			"ok": false,
			"reason": "the file holds a %s where a save object was expected" % _type_name(typeof(parsed)),
			"payload": {},
		}
	return {"ok": true, "reason": "", "payload": parsed as Dictionary}


static func _refusal(story_id: String, schema_version: int, reason: String) -> Dictionary:
	return {
		"ok": false,
		"reason": reason,
		"story_id": story_id,
		"schema_version": schema_version,
		"saved_at": 0,
		"state": {},
		"progress": {},
	}


static func _default_for(field_name: String) -> Variant:
	var value: Variant = DEFAULTS[field_name]
	if value is Dictionary:
		return (value as Dictionary).duplicate(true)
	return value


static func _type_name(type: int) -> String:
	match type:
		TYPE_NIL:
			return "nothing"
		TYPE_STRING:
			return "string"
		TYPE_INT:
			return "number"
		TYPE_FLOAT:
			return "number"
		TYPE_ARRAY:
			return "list"
		TYPE_DICTIONARY:
			return "object"
		_:
			return "value"


static func _warn_once(path: String, reason: String) -> void:
	if _warned_paths.has(path):
		return
	_warned_paths[path] = true
	push_warning("Not overwriting %s: %s" % [path, reason])
	Log.warn("Not overwriting %s: %s" % [path, reason], "SaveStore")
