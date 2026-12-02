class_name SaveStore
extends RefCounted
## Local single-player saves: one JSON file per story under user://saves/.
##
## Group play does not rely on these (the relay holds the shared progress), but a story
## started offline must survive the app being swiped away mid-puzzle.

const SAVE_DIR := "user://saves"


static func ensure_dir() -> bool:
	var error := DirAccess.make_dir_recursive_absolute(SAVE_DIR)
	if error != OK:
		push_warning("Could not create %s (%s)" % [SAVE_DIR, error_string(error)])
		return false
	return true


static func save_path(story_id: String) -> String:
	return SAVE_DIR.path_join("%s.json" % story_id)


static func save_progress(story_id: String, state: Dictionary, progress: Dictionary) -> bool:
	if not ensure_dir():
		return false
	var payload := {
		"schema_version": 1,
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


static func load_progress(story_id: String) -> Dictionary:
	var path := save_path(story_id)
	if not FileAccess.file_exists(path):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not (parsed is Dictionary):
		push_warning("Save file %s is corrupt" % path)
		return {}
	return parsed as Dictionary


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