class_name StoryDownloadQueue
extends Node
## Fetches the several small files of a "files" story pack, one at a time.
##
## StoryDownloader is single-flight on purpose (one HTTPRequest, one download_file target), so a
## pack that arrives as story.json + manifest.json + text/*.json needs something that queues them
## and refuses the whole pack if any single file fails. A half-installed story is worse than a
## refused one: it would land in user://stories/ and half-play.
##
## Owns its own StoryDownloader so a pack download can never collide with a catalog refresh on
## the Catalog autoload's downloader.

signal finished(ok: bool, reason: String)

var _downloader: StoryDownloader = null
var _items: Array[Dictionary] = []
var _index := 0
var _running := false


func _ready() -> void:
	_downloader = StoryDownloader.new()
	_downloader.name = "PackFileDownloader"
	add_child(_downloader)
	_downloader.finished.connect(_on_file_finished)


## items: Array[Dictionary] of {"url": String, "path": String}, in the order they should land.
## Returns {"ok", "reason"} for the *start* of the job; listen to finished() for the outcome.
func start(items: Array[Dictionary]) -> Dictionary:
	if _running:
		return {"ok": false, "reason": "a story download is already running"}
	if items.is_empty():
		return {"ok": false, "reason": "the story pack lists no files to download"}

	_items = items
	_index = 0
	_running = true
	return _fetch_current()


func is_busy() -> bool:
	return _running


func cancel() -> void:
	_running = false
	_items.clear()
	_index = 0
	if _downloader != null:
		_downloader.cancel()


func _fetch_current() -> Dictionary:
	var item: Dictionary = _items[_index]
	var url := String(item.get("url", ""))
	var target := String(item.get("path", ""))
	var error := _downloader.download_file(url, target)
	if error != OK:
		_finish(false, "could not download %s (%s)" % [url, error_string(error)])
		return {"ok": false, "reason": "download could not start (%s)" % error_string(error)}
	return {"ok": true, "reason": "downloading %d of %d files" % [_index + 1, _items.size()]}


func _on_file_finished(ok: bool, path: String, reason: String) -> void:
	if not _running:
		return
	if not ok:
		_finish(false, "%s: %s" % [path, reason])
		return

	_index += 1
	if _index < _items.size():
		var started := _fetch_current()
		if not bool(started["ok"]):
			_finish(false, String(started["reason"]))
		return

	_finish(true, "")


func _finish(ok: bool, reason: String) -> void:
	_running = false
	_items.clear()
	_index = 0
	if not ok:
		Log.warn("Story pack download failed: %s" % reason, "StoryDownloadQueue")
	finished.emit(ok, reason)
