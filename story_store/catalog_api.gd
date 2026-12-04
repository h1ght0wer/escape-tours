extends Node
## Which stories exist on this device (autoload name: `Catalog`).
##
## Merges three sources into one list the UI can show:
##   - bundled:    res://content/catalog.json + res://content/stories/<id>/
##   - installed:  user://stories/ index written by story_store/
##   - remote:     a hosted catalog JSON with the same shape, plus download URLs and checksums
##
## A remote entry is only listed when it can be installed safely, and a download is only
## installed after its published sha256 has been checked against the bytes that actually arrived
## (ADR-0014). An entry that fails is reported through rejected_entries() and Log rather than
## half-installed: a story that half-plays is worse than a story that refuses to arrive.
##
## Two pack shapes, chosen by the entry itself:
##   "pack": "pck"   one file, fetched to user://tmp/<id>.pck, verified, then loaded with
##                   ProjectSettings.load_resource_pack(). Carries art and audio.
##   "pack": "files" base_url + files[] of JSON, fetched one at a time into user://tmp/<id>/,
##                   verified, then installed with StoryPack.install_from_folder(). Publishable
##                   from any web server, which is what a story author without Godot needs.
## "pack" may be omitted: it is inferred from "url" ending in .pck or from base_url/files.

const BUNDLED_CATALOG_PATH := "res://content/catalog.json"
const REMOTE_DOWNLOAD_PATH := "user://tmp/remote_catalog.json"
const SCRATCH_ROOT := "user://tmp"

const PACK_PCK := "pck"
const PACK_FILES := "files"
const PACK_KINDS: Array[String] = [PACK_PCK, PACK_FILES]

## What a remote entry must publish before it is allowed anywhere near the story store.
## content/schema/catalog.schema.json repeats this list; tools/schema_lint.gd fails if the two
## drift, because the schema an author reads and the gate that checks them must be the same rule.
const REQUIRED_REMOTE_FIELDS: PackedStringArray = ["id", "checksum_sha256"]

signal catalog_changed
signal download_finished(story_id: String, ok: bool, reason: String)

var remote_catalog_url: String = ""

## Where the last remote catalog was fetched from, so an entry may name its files relative to
## the catalog instead of repeating the host in every entry.
var _remote_source_url: String = ""

var _bundled: Dictionary = {}
var _remote: Dictionary = {}
var _installed: Dictionary = {}
var _entries: Array[Dictionary] = []
var _rejected: Array[Dictionary] = []
var _downloader: StoryDownloader = null
var _download_queue: StoryDownloadQueue = null
var _pending_download_entry: Dictionary = {}


func _ready() -> void:
	_downloader = StoryDownloader.new()
	_downloader.name = "StoryDownloader"
	add_child(_downloader)
	_downloader.finished.connect(_on_download_finished)

	_download_queue = StoryDownloadQueue.new()
	_download_queue.name = "StoryDownloadQueue"
	add_child(_download_queue)
	_download_queue.finished.connect(_on_pack_files_finished)

	# The remote catalog is fetched when asked for (the story browser's Refresh button, or a
	# -- --catalog URL in a check), never silently at boot: a phone should not download a
	# stranger's list of stories without anyone asking.
	remote_catalog_url = DevConfig.flag("catalog")
	refresh()


## Rebuilds the merged entry list from all sources.
func refresh() -> void:
	_bundled = _read_catalog(BUNDLED_CATALOG_PATH)
	_installed = LocalStoryStore.index().get("installed", {}) as Dictionary
	_entries.clear()
	_rejected.clear()

	var seen: Dictionary = {}
	for entry: Dictionary in _merged(_bundled):
		var story_id := String(entry.get("id", ""))
		if story_id.is_empty() or seen.has(story_id):
			continue
		seen[story_id] = true
		if not LocalStoryStore.is_valid_story_id(story_id):
			_reject(story_id, "bundled catalog entry has an unusable id")
			continue
		_entries.append(entry)

	for story_id: String in _installed:
		if seen.has(story_id):
			continue
		seen[story_id] = true
		if not LocalStoryStore.is_valid_story_id(story_id):
			_reject(story_id, "installed story has an unusable id in the index")
			continue
		var installed_entry: Dictionary = _installed[story_id]
		_entries.append({
			"id": story_id,
			"title": story_id,
			"version": int(installed_entry.get("version", 1)),
			"bundled": false,
			"installed": true,
			"checksum_sha256": String(installed_entry.get("checksum_sha256", "")),
			"url": String(installed_entry.get("url", "")),
		})

	for entry: Dictionary in _merged(_remote):
		var story_id := String(entry.get("id", ""))
		if story_id.is_empty() or seen.has(story_id):
			continue
		seen[story_id] = true
		var problem := _entry_problem(entry, true)
		if not problem.is_empty():
			_reject(story_id, problem)
			continue
		_entries.append(entry)

	catalog_changed.emit()


## Listings and paths are re-derived from what is on disk rather than from the snapshot `refresh()` built,
## because two things can go away underneath that snapshot: an installed story folder, and the pack file a
## mount was made from - `ProjectSettings.load_resource_pack()` has no counterpart here (ADR-0013), so the
## honest move is to stop offering what that mount mounted rather than pretend it is still a story
## (ADR-0014, OI-28). Returns the ids dropped, and says so on `catalog_changed` when anything went.
func reap_gone_stories() -> PackedStringArray:
	var dropped: PackedStringArray = []
	for story_id: String in StoryPack.loaded_story_ids():
		if StoryPack.is_mounted_usable(story_id):
			continue
		StoryPack.unload(story_id)
		Log.warn("Story '%s' was mounted from a pack that is no longer on disk; it is no longer offered" % story_id, "Catalog")
		dropped.append(story_id)
	for index in range(_entries.size() - 1, -1, -1):
		var entry: Dictionary = _entries[index]
		if not bool(entry.get("installed", false)):
			continue
		var story_id := String(entry.get("id", ""))
		if LocalStoryStore.is_installed(story_id) or StoryPack.is_mounted_usable(story_id):
			continue
		_reject(story_id, "the installed story folder is no longer on disk")
		# `remove_at` rather than `remove`: this list is typed as Array[Dictionary], and a typed array in this
		# engine build only has the former (ADR-0013).
		_entries.remove_at(index)
		dropped.append(story_id)
	if not dropped.is_empty():
		catalog_changed.emit()
	return dropped


func entries() -> Array[Dictionary]:
	reap_gone_stories()
	return _entries


func story_ids() -> PackedStringArray:
	reap_gone_stories()
	var ids: PackedStringArray = []
	for entry: Dictionary in _entries:
		ids.append(String(entry.get("id", "")))
	return ids


## Remote entries that were read but refused, as {"id", "reason"} - the reason a story is
## missing from the browser, which is otherwise invisible to whoever published the catalog.
func rejected_entries() -> Array[Dictionary]:
	return _rejected


func entry_for(story_id: String) -> Dictionary:
	for entry: Dictionary in _entries:
		if String(entry.get("id", "")) == story_id:
			return entry
	return {}


func is_installed(story_id: String) -> bool:
	return LocalStoryStore.is_installed(story_id) or StoryPack.is_mounted_usable(story_id)

## True when this story can be started right now: it ships inside the app, or it is installed
## on the device. A bundled story is not "installed" in the user:// sense, but refusing to play
## it because of that would leave a fresh phone with a dead story browser.
func is_playable(story_id: String) -> bool:
	if is_installed(story_id):
		return true
	return bool(entry_for(story_id).get("bundled", false))


## "pck" or "files" for an entry, "" when it declares no source the downloader can use.
func pack_kind_for(story_id: String) -> String:
	return _pack_kind(entry_for(story_id))


## True when this entry can be downloaded and installed right now.
func is_downloadable(story_id: String) -> bool:
	return entry_problem(story_id).is_empty()


## "" when this entry could be installed, otherwise the reason it cannot - shown on the story
## browser instead of a Download button that silently does nothing.
func entry_problem(story_id: String) -> String:
	var entry := entry_for(story_id)
	if entry.is_empty():
		return "unknown story '%s'" % story_id
	if is_installed(story_id):
		return "story '%s' is already installed" % story_id
	if bool(entry.get("bundled", false)):
		return "story '%s' ships inside the app and needs no download" % story_id
	return _entry_problem(entry, true)


## Where story_loader.gd must read this story from. "" for an id this app may not build a
## path from, so Session.load_story() reports it instead of opening a directory.
func story_dir_for(story_id: String) -> String:
	if not LocalStoryStore.is_valid_story_id(story_id):
		Log.warn("Refusing to resolve a story path from the invalid id '%s'" % story_id, "Catalog")
		return ""
	var from_pack := StoryPack.loaded_pack_dir(story_id)
	if not from_pack.is_empty():
		if not StoryPack.is_mounted_usable(story_id):
			# The pack file is gone. res:// may still show the folder this session mounted, but a path to it
			# would be a promise this device cannot keep, so it is answered as the unknown story it now is
			# and `Session.load_story()` reports that (ADR-0014, OI-28).
			StoryPack.unload(story_id)
			Log.warn("Story '%s' is mounted from a pack that is no longer on disk" % story_id, "Catalog")
			return ""
		return from_pack
	if LocalStoryStore.is_installed(story_id):
		return LocalStoryStore.installed_dir(story_id)
	return "res://content/stories/%s" % story_id


func title_for(story_id: String) -> String:
	var entry := entry_for(story_id)
	if entry.is_empty():
		return story_id
	var helper := Story.new()
	return helper.localize(entry.get("title", story_id), story_id)


func manifest_for(story_id: String) -> Dictionary:
	var story_dir := story_dir_for(story_id)
	if story_dir.is_empty():
		return {}
	var path := story_dir.path_join("manifest.json")
	if not FileAccess.file_exists(path):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if parsed is Dictionary:
		return parsed
	return {}


## Starts an async download for a catalog entry. Returns {"ok", "reason"} for the *start*;
## the outcome arrives on download_finished(story_id, ok, reason).
func download_story(story_id: String) -> Dictionary:
	var entry := entry_for(story_id)
	if entry.is_empty():
		return {"ok": false, "reason": "unknown story '%s'" % story_id}
	var problem := entry_problem(story_id)
	if not problem.is_empty():
		return {"ok": false, "reason": problem}

	if _download_queue.is_busy() or _downloader.busy:
		return {"ok": false, "reason": "another download is still running"}

	_pending_download_entry = entry
	var kind := _pack_kind(entry)

	if kind == PACK_PCK:
		var url := _entry_url(entry, "url")
		_note_plain_http(story_id, url)
		var error := _downloader.download_file(url, _pack_scratch_path(story_id))
		if error != OK:
			_pending_download_entry = {}
			return {"ok": false, "reason": "download could not start (%s)" % error_string(error)}
		return {"ok": true, "reason": "downloading the story pack"}

	var items := _pack_file_items(entry)
	if items.is_empty():
		_pending_download_entry = {}
		return {"ok": false, "reason": "story '%s' lists no files that can be downloaded" % story_id}
	_note_plain_http(story_id, String(entry.get("base_url", "")))
	var started := _download_queue.start(items)
	if not bool(started["ok"]):
		_pending_download_entry = {}
		return {"ok": false, "reason": String(started["reason"])}
	return {"ok": true, "reason": String(started["reason"])}


func refresh_remote(url: String = "") -> Dictionary:
	var target := url if not url.is_empty() else remote_catalog_url
	if target.is_empty():
		return {"ok": false, "reason": "no remote catalog URL (pass -- --catalog https://...)"}
	if _downloader.busy or _download_queue.is_busy():
		return {"ok": false, "reason": "another download is still running"}
	# Recorded before the fetch so entries that name their files relative to the catalog can be
	# validated when the catalog lands.
	_remote_source_url = target
	var error := _downloader.download_file(target, REMOTE_DOWNLOAD_PATH)
	if error != OK:
		return {"ok": false, "reason": "could not start the catalog fetch (%s)" % error_string(error)}
	return {"ok": true, "reason": "fetching"}


func remove_installed(story_id: String) -> bool:
	var ok := LocalStoryStore.remove(story_id)
	StoryPack.unload(story_id)
	refresh()
	return ok


## Where an in-flight files pack lands. Always user://tmp/, never the installed folder, so a
## refused download leaves nothing behind in the story store.
func scratch_dir_for(story_id: String) -> String:
	if not LocalStoryStore.is_valid_story_id(story_id):
		return ""
	return SCRATCH_ROOT.path_join(story_id)


func _pack_scratch_path(story_id: String) -> String:
	var scratch := scratch_dir_for(story_id)
	if scratch.is_empty():
		return ""
	return "%s.pck" % scratch


func _clear_scratch(story_id: String) -> void:
	var scratch := scratch_dir_for(story_id)
	if scratch.is_empty():
		return
	if DirAccess.dir_exists_absolute(scratch):
		if not LocalStoryStore.remove_tree(scratch):
			Log.warn("Could not clear download scratch %s" % scratch, "Catalog")
	if FileAccess.file_exists(_pack_scratch_path(story_id)):
		DirAccess.remove_absolute(_pack_scratch_path(story_id))


## Why a remote entry is not allowed to install. "" means it is safe to download.
func _entry_problem(entry: Dictionary, remote: bool) -> String:
	var story_id := String(entry.get("id", ""))
	if story_id.is_empty():
		return "catalog entry has no id"
	if not LocalStoryStore.is_valid_story_id(story_id):
		return "story id '%s' is not a usable folder name (allowed: %s)" % [
			story_id, LocalStoryStore.STORY_ID_PATTERN
		]
	if not remote:
		return ""

	for field: String in REQUIRED_REMOTE_FIELDS:
		if String(entry.get(field, "")).strip_edges().is_empty():
			return "story '%s' publishes no '%s'; a downloadable story must publish both" % [
				story_id, field
			]
	if not Checksum.is_valid_digest(String(entry.get("checksum_sha256", ""))):
		return "story '%s' publishes a checksum that is not %d hex characters" % [
			story_id, Checksum.DIGEST_HEX_LENGTH
		]

	# A story that needs a newer app is refused before its files are fetched (ADR-0015): the download
	# is the expensive part, and a story that arrives and then refuses to load is worse than one that
	# never left the catalog. StoryValidator refuses the same story again at load time.
	if entry.has("min_app_version"):
		var needed := String(entry["min_app_version"])
		if not AppVersion.is_valid(needed):
			return "story '%s' publishes min_app_version '%s'; a version looks like 0.1.0" % [
				story_id, needed
			]
		if not AppVersion.at_least(AppVersion.current(), needed):
			return "story '%s' needs app version %s; this app is %s - update the app" % [
				story_id, needed, AppVersion.current()
			]

	var kind := _pack_kind(entry)
	match kind:
		PACK_PCK:
			if not _is_http_url(_entry_url(entry, "url")):
				return "story '%s' has no http(s) URL for its .pck" % story_id
		PACK_FILES:
			if not _is_http_url(_entry_url(entry, "base_url")):
				return "story '%s' has no http(s) base_url for its JSON files" % story_id
			var files: Variant = entry.get("files", null)
			if not (files is Array) or (files as Array).is_empty():
				return "story '%s' declares pack type 'files' but lists no files" % story_id
			if not (files as Array).has(StoryLoader.STORY_FILE_NAME):
				return "story '%s' file list does not include %s" % [story_id, StoryLoader.STORY_FILE_NAME]
			for raw: Variant in (files as Array):
				var relative := String(raw)
				if not StoryPack.is_safe_relative_path(relative):
					return "story '%s' lists the unusable file '%s'" % [story_id, relative]
				if relative.get_extension().to_lower() != "json":
					return "story '%s' lists '%s'; a files pack carries JSON only" % [story_id, relative]
		_:
			return "story '%s' declares pack type '%s' (supported: %s)" % [
				story_id, String(entry.get("pack", "")), ", ".join(PACK_KINDS)
			]
	return ""


func _pack_kind(entry: Dictionary) -> String:
	if entry.is_empty():
		return ""
	var declared := String(entry.get("pack", "")).to_lower()
	if PACK_KINDS.has(declared):
		return declared
	var url := String(entry.get("url", ""))
	if not url.is_empty() and StoryPack.is_pack_extension(url):
		return PACK_PCK
	if not String(entry.get("base_url", "")).is_empty() or entry.has("files"):
		return PACK_FILES
	return ""


func _pack_file_items(entry: Dictionary) -> Array[Dictionary]:
	var items: Array[Dictionary] = []
	var story_id := String(entry.get("id", ""))
	var scratch := scratch_dir_for(story_id)
	if scratch.is_empty():
		return items
	var base := _entry_url(entry, "base_url").trim_suffix("/")
	for raw: Variant in (entry.get("files", []) as Array):
		var relative := String(raw)
		if not StoryPack.is_safe_relative_path(relative):
			continue
		items.append({
			"url": "%s/%s" % [base, relative],
			"path": scratch.path_join(relative),
		})
	return items


## An entry's download source. Absolute URLs are used as published; a relative one is resolved
## against the catalog it came from, so a hosted catalog can list "stories/<id>/" instead of
## repeating its own host in every entry.
func _entry_url(entry: Dictionary, field: String) -> String:
	var value := String(entry.get(field, "")).strip_edges()
	if value.is_empty():
		return ""
	if _is_http_url(value):
		return value
	if _remote_source_url.is_empty():
		return ""
	var base := _remote_source_url.get_base_dir()
	if base.ends_with("/"):
		return base + value.trim_prefix("/")
	return "%s/%s" % [base, value.trim_prefix("/")]


## Plain http is for a local fixture or a LAN dev server. It is logged because a phone build
## refuses cleartext traffic by default (ADR-0014).
func _note_plain_http(story_id: String, url: String) -> void:
	if url.begins_with("http://"):
		Log.warn("story '%s' is served over plain http (%s); a hosted catalog must use https" % [
			story_id, url
		], "Catalog")


func _is_http_url(url: String) -> bool:
	return url.begins_with("https://") or url.begins_with("http://")


func _on_download_finished(ok: bool, path: String, reason: String) -> void:
	if path == REMOTE_DOWNLOAD_PATH:
		if ok:
			_remote = _read_catalog(path)
			refresh()
		download_finished.emit("", ok, reason)
		return

	var entry := _pending_download_entry
	_pending_download_entry = {}
	if entry.is_empty():
		return
	var story_id := String(entry.get("id", ""))
	if not ok:
		_clear_scratch(story_id)
		download_finished.emit(story_id, false, reason)
		return

	# Verify the bytes before the pack is loaded: load_resource_pack() makes
	# res://content/stories/<id> visible to the whole app at once (ADR-0014).
	var verdict := Checksum.verify_download(path, String(entry.get("checksum_sha256", "")))
	if not bool(verdict["ok"]):
		_clear_scratch(story_id)
		_reject(story_id, String(verdict["reason"]))
		download_finished.emit(story_id, false, String(verdict["reason"]))
		return

	var result := StoryPack.load_pack(path, story_id)
	if not bool(result["ok"]):
		_clear_scratch(story_id)
		_reject(story_id, String(result["reason"]))
		download_finished.emit(story_id, false, String(result["reason"]))
		return

	# A pack that mounts a story this build cannot play is refused the same way a loose pack is.
	# Godot has no way to unmount a resource pack, so the folder stays visible to this session
	# until the app is restarted even though the pack file is deleted - recorded in
	# docs/design/outstanding_issues.md.
	StoryLoader.clear_cache()
	var validation := StoryLoader.load_from_dir(
		String(result["dir"]), String(Settings.get_value("locale", "en"))
	)
	if not bool(validation["ok"]):
		var problems: PackedStringArray = validation["errors"]
		var why := "; ".join(problems)
		StoryLoader.clear_cache()
		StoryPack.unload(story_id)
		LocalStoryStore.remove(story_id)
		_clear_scratch(story_id)
		_reject(story_id, "story '%s' will not play on this device: %s" % [story_id, why])
		download_finished.emit(story_id, false, why)
		return
	StoryLoader.clear_cache()

	var registered := LocalStoryStore.register(
		story_id,
		String(entry.get("checksum_sha256", "")),
		int(entry.get("version", 1)),
		String(entry.get("url", ""))
	)
	_clear_scratch(story_id)
	if not registered:
		StoryPack.unload(story_id)
		_reject(story_id, "could not register the installed pack in the index")
		download_finished.emit(story_id, false, "could not register the installed pack")
		return

	refresh()
	download_finished.emit(story_id, true, "")


func _on_pack_files_finished(ok: bool, reason: String) -> void:
	var entry := _pending_download_entry
	_pending_download_entry = {}
	if entry.is_empty():
		return
	var story_id := String(entry.get("id", ""))
	if not ok:
		_clear_scratch(story_id)
		download_finished.emit(story_id, false, reason)
		return

	var scratch := scratch_dir_for(story_id)

	# Step one: are these the bytes the catalog promised? Verified here as well as inside
	# StoryPack so the order the policy is written in is the order it happens in.
	var verdict := Checksum.verify_download(
		scratch.path_join(StoryLoader.STORY_FILE_NAME), String(entry.get("checksum_sha256", ""))
	)
	if not bool(verdict["ok"]):
		_clear_scratch(story_id)
		_reject(story_id, String(verdict["reason"]))
		download_finished.emit(story_id, false, String(verdict["reason"]))
		return

	# Step two: can this build actually play the story? Validated while it is still scratch, so a
	# story with a wall no group can get past is never installed and the player is told why at the
	# moment they asked for it (ADR-0014). The loader caches by folder and a re-download reuses the
	# same scratch path, so the cache is cleared around a scratch read.
	StoryLoader.clear_cache()
	var validation := StoryLoader.load_from_dir(scratch, String(Settings.get_value("locale", "en")))
	if not bool(validation["ok"]):
		var problems: PackedStringArray = validation["errors"]
		var why := "; ".join(problems)
		StoryLoader.clear_cache()
		_clear_scratch(story_id)
		_reject(story_id, "story '%s' will not play on this device: %s" % [story_id, why])
		download_finished.emit(story_id, false, why)
		return
	StoryLoader.clear_cache()

	# Step three: install. install_from_folder() verifies the checksum again on the copy it wrote,
	# and a refusal there removes the whole install - no half-install is ever registered.
	var install := StoryPack.install_from_folder(
		scratch,
		story_id,
		String(entry.get("checksum_sha256", "")),
		true
	)
	_clear_scratch(story_id)
	if not bool(install["ok"]):
		_reject(story_id, String(install["reason"]))
		download_finished.emit(story_id, false, String(install["reason"]))
		return

	refresh()
	Log.info("Installed story '%s' from %s" % [story_id, String(entry.get("base_url", ""))], "Catalog")
	download_finished.emit(story_id, true, "")


func _read_catalog(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not (parsed is Dictionary):
		Log.warn("Catalog at %s is not a JSON object" % path, "Catalog")
		return {}
	var catalog: Dictionary = parsed as Dictionary
	if not (catalog.get("stories", []) is Array):
		Log.warn("Catalog at %s has no 'stories' array" % path, "Catalog")
		return {}
	return catalog


func _merged(catalog: Dictionary) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for raw: Variant in (catalog.get("stories", []) as Array):
		if raw is Dictionary:
			result.append(raw as Dictionary)
	return result


func _reject(story_id: String, reason: String) -> void:
	_rejected.append({"id": story_id, "reason": reason})
	Log.warn("Catalog refused an entry: %s" % reason, "Catalog")
