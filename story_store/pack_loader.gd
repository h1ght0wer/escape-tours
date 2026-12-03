class_name StoryPack
extends RefCounted
## Loads a downloadable story pack.
##
## Two pack shapes are supported because they solve different problems:
##   1. A folder of JSON files (story.json + manifest.json + text/*.json) - simple,
##      debuggable, and publishable from any web server without Godot. JSON only: anything
##      else in the folder is reported and skipped.
##   2. A .pck built with Godot's pack format, loaded through
##      ProjectSettings.load_resource_pack() - one file, one checksum, and the story's
##      art/audio arrive with it.
##
## Packs always land in user://stories/<story_id>/; res:// is read-only on Android.
##
## A checksum is verified before an install is registered, and require_checksum makes the
## absence of a published one a refusal rather than a warning - which is the rule for anything
## fetched over HTTP (ADR-0014).

const SUPPORTED_PACK_EXTENSIONS: PackedStringArray = ["pck"]

static var _loaded_packs: Dictionary = {}


## Returns {"ok": bool, "reason": String, "dir": String}
##
## require_checksum is what a download passes: without a published sha256 of story.json the
## install is refused. A bundled or hand-copied story may still pass "" and get the lenient
## treatment (ADR-0014).
static func install_from_folder(
	source_dir: String,
	story_id: String,
	checksum: String = "",
	require_checksum: bool = false
) -> Dictionary:
	if not LocalStoryStore.is_valid_story_id(story_id):
		return {
			"ok": false,
			"reason": "invalid story id '%s' (use %s)" % [story_id, LocalStoryStore.STORY_ID_PATTERN],
			"dir": "",
		}
	if not LocalStoryStore.ensure_root():
		return {"ok": false, "reason": "could not create the story store", "dir": ""}
	if not FileAccess.file_exists(source_dir.path_join("story.json")):
		return {"ok": false, "reason": "source folder has no story.json", "dir": ""}

	var target_dir := LocalStoryStore.installed_dir(story_id)
	var copy_error := DirAccess.make_dir_recursive_absolute(target_dir.path_join("text"))
	if copy_error != OK:
		return {"ok": false, "reason": "could not create %s" % target_dir, "dir": ""}

	for file_name: String in _json_files_in(source_dir):
		if not is_safe_relative_path(file_name):
			Log.warn("Skipping '%s' in the story pack for '%s'" % [file_name, story_id], "StoryPack")
			continue
		var error := DirAccess.copy_absolute(
			source_dir.path_join(file_name),
			target_dir.path_join(file_name)
		)
		if error != OK:
			LocalStoryStore.remove(story_id)
			return {"ok": false, "reason": "could not copy %s (%s)" % [file_name, error_string(error)], "dir": ""}

	var skipped := _non_json_files_in(source_dir)
	if not skipped.is_empty():
		Log.warn("A folder pack carries JSON only; '%s' is not installed (use a .pck for art and audio)" \
			% ", ".join(skipped), "StoryPack '%s'" % story_id)

	var story_checksum := Checksum.file_sha256(target_dir.path_join("story.json"))
	if require_checksum:
		var verdict := Checksum.verify_download(target_dir.path_join("story.json"), checksum)
		if not bool(verdict["ok"]):
			LocalStoryStore.remove(story_id)
			return {"ok": false, "reason": String(verdict["reason"]), "dir": ""}
	elif not checksum.is_empty() and not Checksum.matches(target_dir.path_join("story.json"), checksum):
		LocalStoryStore.remove(story_id)
		return {"ok": false, "reason": "checksum mismatch for story.json", "dir": ""}

	if not LocalStoryStore.register(story_id, story_checksum, 1, ""):
		return {"ok": false, "reason": "could not register the story in the index", "dir": ""}
	return {"ok": true, "reason": "", "dir": target_dir}


## Loads a .pck into the running project. The pack must contain content/stories/<id>/.
## The verified pack file is moved out of download scratch into user://stories/packs/ first, so
## user://tmp/ only ever holds a download in flight and an installed pack has a stable path.
static func load_pack(pack_path: String, story_id: String) -> Dictionary:
	if not FileAccess.file_exists(pack_path):
		return {"ok": false, "reason": "pack not found: %s" % pack_path, "dir": ""}
	if _loaded_packs.has(story_id):
		if is_mounted_usable(story_id):
			return {"ok": true, "reason": "already loaded", "dir": String(_loaded_packs[story_id])}
		# The pack this session mounted is no longer on disk. Forgetting the mount is what lets the rest of
		# this function re-establish it from a file that is actually there (OI-28).
		unload(story_id)

	if not LocalStoryStore.ensure_root():
		return {"ok": false, "reason": "could not create the story store", "dir": ""}

	var installed_pack := install_path_for(story_id)
	if not installed_pack.is_empty() and installed_pack != pack_path:
		var parent_error := DirAccess.make_dir_recursive_absolute(installed_pack.get_base_dir())
		if parent_error != OK:
			return {"ok": false, "reason": "could not create %s" % installed_pack.get_base_dir(), "dir": ""}
		if FileAccess.file_exists(installed_pack):
			DirAccess.remove_absolute(installed_pack)
		var move_error := DirAccess.rename_absolute(pack_path, installed_pack)
		if move_error != OK:
			return {
				"ok": false,
				"reason": "could not move the pack to %s (%s)" % [installed_pack, error_string(move_error)],
				"dir": "",
			}
		pack_path = installed_pack

	if not ProjectSettings.has_method("load_resource_pack"):
		return {"ok": false, "reason": "this build cannot load resource packs", "dir": ""}

	var error: Error = ProjectSettings.call("load_resource_pack", pack_path)
	if error != OK:
		return {"ok": false, "reason": "load_resource_pack failed (%s)" % error_string(error), "dir": ""}

	var story_dir := "res://content/stories/%s" % story_id
	if not FileAccess.file_exists(story_dir.path_join("story.json")):
		return {"ok": false, "reason": "pack does not contain %s/story.json" % story_dir, "dir": ""}

	if not record_mount(story_id, story_dir):
		return {
			"ok": false,
			"reason": "the pack was mounted but nothing at %s answers for it any more" % LocalStoryStore.pack_path(story_id),
			"dir": "",
		}
	return {"ok": true, "reason": "", "dir": story_dir}


## Where this story's .pck belongs once installed ("" for an unusable id).
static func install_path_for(story_id: String) -> String:
	return LocalStoryStore.pack_path(story_id)


## The mount half of `load_pack()`, kept separate so a mount is always a fact with a pack file behind it.
## A mount cannot be undone in this engine build (ADR-0013), so the only protection available is to refuse
## to remember one that has nothing on disk to answer for it (OI-28).
static func record_mount(story_id: String, story_dir: String) -> bool:
	if story_id.is_empty() or story_dir.is_empty():
		return false
	if not FileAccess.file_exists(LocalStoryStore.pack_path(story_id)):
		Log.warn("Not mounting '%s': no pack file at %s answers for it" % [story_id, LocalStoryStore.pack_path(story_id)], "StoryPack")
		return false
	if not FileAccess.file_exists(story_dir.path_join("story.json")):
		Log.warn("Not mounting '%s': %s has no story.json" % [story_id, story_dir], "StoryPack")
		return false
	_loaded_packs[story_id] = story_dir
	return true


## True while a mount still has something on disk behind it: the pack file this session mounted, and the
## story folder it mounted. When either is gone the mount is provisional - res:// may still show the folder,
## but nothing on this device can be asked to play it (OI-28).
static func is_mounted_usable(story_id: String) -> bool:
	var story_dir := String(_loaded_packs.get(story_id, ""))
	if story_dir.is_empty():
		return false
	if not FileAccess.file_exists(LocalStoryStore.pack_path(story_id)):
		return false
	return FileAccess.file_exists(story_dir.path_join("story.json"))


## Which stories this session mounted, whatever their mounts are worth.
static func loaded_story_ids() -> PackedStringArray:
	var ids: PackedStringArray = []
	for story_id: String in _loaded_packs:
		ids.append(String(story_id))
	ids.sort()
	return ids


## Clears a loaded pack from this session. The pack stays on disk, so the next run can load it
## again - see docs/design/outstanding_issues.md.
static func unload(story_id: String) -> void:
	_loaded_packs.erase(story_id)


static func is_pack_extension(path: String) -> bool:
	return SUPPORTED_PACK_EXTENSIONS.has(path.get_extension().to_lower())


static func loaded_pack_dir(story_id: String) -> String:
	return String(_loaded_packs.get(story_id, ""))


static func _json_files_in(dir_path: String) -> PackedStringArray:
	var names: PackedStringArray = []
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return names
	dir.list_dir_begin()
	var entry := dir.get_next()
	while not entry.is_empty():
		if dir.current_is_dir():
			for nested: String in _json_files_in(dir_path.path_join(entry)):
				names.append(entry.path_join(nested))
		elif entry.get_extension().to_lower() == "json":
			names.append(entry)
		entry = dir.get_next()
	dir.list_dir_end()
	return names


## What a folder pack cannot carry, so the author hears about it instead of shipping a story
## with silent missing art (ADR-0014).
static func _non_json_files_in(dir_path: String) -> PackedStringArray:
	var names: PackedStringArray = []
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return names
	dir.list_dir_begin()
	var entry := dir.get_next()
	while not entry.is_empty():
		if dir.current_is_dir():
			for nested: String in _non_json_files_in(dir_path.path_join(entry)):
				names.append(entry.path_join(nested))
		elif entry.get_extension().to_lower() != "json":
			names.append(entry)
		entry = dir.get_next()
	dir.list_dir_end()
	return names


## A relative path from a folder listing or a catalog entry may never climb out of the folder
## it belongs to: no absolute paths, no "..", no empty segments.
static func is_safe_relative_path(file_name: String) -> bool:
	if file_name.is_empty() or file_name.begins_with("/") or file_name.contains(".."):
		return false
	if file_name.contains("//"):
		return false
	return true