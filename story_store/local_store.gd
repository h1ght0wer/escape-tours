class_name LocalStoryStore
extends RefCounted
## Installed stories on the device: user://stories/<story_id>/ plus an index.
##
## Downloaded stories must not live under res:// (that folder is inside the signed .pck on
## Android, read-only), so installs go to user:// and the catalog merges bundled + installed
## entries. Each install keeps its checksum so a re-download can be verified and a corrupt
## install can be rejected rather than half-played; a story that arrived over HTTP always
## carries one (ADR-0014).

const ROOT_DIR := "user://stories"
const INDEX_PATH := "user://stories/index.json"

## Where a downloaded .pck pack is kept after its checksum was verified, so a story bought from a
## hosted catalog still loads after the next launch (ADR-0014).
const PACK_DIR := "user://stories/packs"

## A story id becomes a folder name, and a catalog entry (or a relay message) is not allowed to
## name a path. Ids are validated before any path is built from them: lowercase alphanumerics
## plus "_" and "-", at most 32 characters, so "../" and "a/b" can never reach DirAccess.
const STORY_ID_PATTERN := "^[a-z0-9][a-z0-9_-]{0,31}$"
const MAX_ID_LENGTH := 32

static var _id_regex: RegEx = RegEx.create_from_string(STORY_ID_PATTERN)


static func is_valid_story_id(story_id: String) -> bool:
	if story_id.length() > MAX_ID_LENGTH:
		return false
	return _id_regex != null and _id_regex.search(story_id) != null


static func ensure_root() -> bool:
	var error := DirAccess.make_dir_recursive_absolute(ROOT_DIR)
	if error != OK:
		push_warning("Could not create %s (%s)" % [ROOT_DIR, error_string(error)])
		return false
	return true


static func index() -> Dictionary:
	if not FileAccess.file_exists(INDEX_PATH):
		return {"schema_version": 1, "installed": {}}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(INDEX_PATH))
	if not (parsed is Dictionary):
		push_warning("Story index is corrupt; starting fresh")
		return {"schema_version": 1, "installed": {}}
	var data: Dictionary = parsed as Dictionary
	if not (data.get("installed", {}) is Dictionary):
		data["installed"] = {}
	return data


static func save_index(data: Dictionary) -> bool:
	if not ensure_root():
		return false
	var file := FileAccess.open(INDEX_PATH, FileAccess.WRITE)
	if file == null:
		push_warning("Could not write %s" % INDEX_PATH)
		return false
	file.store_string(JSON.stringify(data, "  "))
	return true


static func installed_dir(story_id: String) -> String:
	if not is_valid_story_id(story_id):
		push_warning("Refusing to build a story path from the invalid id '%s'" % story_id)
		return ""
	return ROOT_DIR.path_join(story_id)


## Where a verified .pck lives once it is installed. It stays out of user://tmp/ on purpose, so
## scratch is only ever scratch and an installed pack has a stable path.
static func pack_path(story_id: String) -> String:
	if not is_valid_story_id(story_id):
		push_warning("Refusing to build a pack path from the invalid id '%s'" % story_id)
		return ""
	return PACK_DIR.path_join("%s.pck" % story_id)


static func is_installed(story_id: String) -> bool:
	return FileAccess.file_exists(installed_dir(story_id).path_join("story.json"))


static func installed_ids() -> PackedStringArray:
	var ids: PackedStringArray = []
	for key: String in (index().get("installed", {}) as Dictionary):
		if is_installed(key):
			ids.append(key)
	ids.sort()
	return ids


static func record(story_id: String) -> Dictionary:
	return (index().get("installed", {}) as Dictionary).get(story_id, {})


## Registers a folder that already contains story.json/manifest.json/text/*.
static func register(story_id: String, checksum: String, version: int, source_url: String) -> bool:
	if not is_valid_story_id(story_id):
		push_warning("Cannot register story with the invalid id '%s'" % story_id)
		return false
	if not is_installed(story_id):
		push_warning("Cannot register story '%s': story.json missing" % story_id)
		return false
	var data := index()
	var installed: Dictionary = data["installed"] as Dictionary
	installed[story_id] = {
		"story_id": story_id,
		"checksum_sha256": checksum,
		"version": version,
		"url": source_url,
		"installed_at": Time.get_unix_time_from_system(),
	}
	data["installed"] = installed
	return save_index(data)


static func remove(story_id: String) -> bool:
	if not is_valid_story_id(story_id):
		push_warning("Cannot remove story with the invalid id '%s'" % story_id)
		return false
	var data := index()
	var installed: Dictionary = data["installed"] as Dictionary
	installed.erase(story_id)
	save_index(data)
	if DirAccess.dir_exists_absolute(installed_dir(story_id)):
		if not remove_tree(installed_dir(story_id)):
			push_warning("Could not delete %s" % installed_dir(story_id))
			return false
	if FileAccess.file_exists(pack_path(story_id)):
		var pack_error := DirAccess.remove_absolute(pack_path(story_id))
		if pack_error != OK:
			push_warning("Could not delete %s (%s)" % [pack_path(story_id), error_string(pack_error)])
			return false
	return true


## Deletes a folder and everything inside it. DirAccess.remove_absolute() only takes a folder that
## is already empty in this engine build, and a story folder always has a text/ subfolder inside it,
## so the tree has to be walked - otherwise a refused download leaves its scratch behind (ADR-0014).
static func remove_tree(path: String) -> bool:
	if not DirAccess.dir_exists_absolute(path):
		return true
	var dir := DirAccess.open(path)
	if dir == null:
		return false

	var clean := true
	dir.list_dir_begin()
	var entry := dir.get_next()
	while not entry.is_empty():
		if dir.current_is_dir():
			if not remove_tree(path.path_join(entry)):
				clean = false
		elif dir.remove(entry) != OK:
			clean = false
		entry = dir.get_next()
	dir.list_dir_end()

	if DirAccess.remove_absolute(path) != OK:
		clean = false
	return clean


static func file_count(story_id: String) -> int:
	var dir := DirAccess.open(installed_dir(story_id))
	if dir == null:
		return 0
	var count := 0
	dir.list_dir_begin()
	var entry := dir.get_next()
	while not entry.is_empty():
		if not dir.current_is_dir():
			count += 1
		entry = dir.get_next()
	dir.list_dir_end()
	return count