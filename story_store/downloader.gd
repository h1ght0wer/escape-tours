class_name StoryDownloader extends Node
## Downloads a story pack (or a catalog JSON) over HTTP(S).
##
## HTTPRequest writes straight to the target path, so a large story pack never has to sit
## in memory on a phone. Downloads always target user:// because res:// is read-only on
## Android once the app is installed.

signal progress(received: int, total: int)
signal finished(ok: bool, target_path: String, reason: String)

const TIMEOUT_S := 30.0

var request: HTTPRequest = null
var target_path: String = ""
var busy := false


func _ready() -> void:
	request = HTTPRequest.new()
	request.name = "HTTPRequest"
	request.timeout = TIMEOUT_S
	add_child(request)
	request.request_completed.connect(_on_request_completed)


## Returns OK when the request was started. Listen to finished() for the outcome.
func download_file(url: String, p_target_path: String) -> Error:
	if busy:
		return ERR_BUSY
	if url.is_empty():
		return ERR_INVALID_PARAMETER

	target_path = p_target_path
	if target_path.begins_with("user://"):
		var parent := target_path.get_base_dir()
		if parent.contains("/"):
			DirAccess.make_dir_recursive_absolute(parent)
	request.download_file = target_path

	var error := request.request(url)
	if error != OK:
		target_path = ""
		Log.error("Could not start download of %s (%s)" % [url, error_string(error)], "StoryDownloader")
		return error

	busy = true
	Log.info("Downloading %s -> %s" % [url, target_path], "StoryDownloader")
	return OK


func cancel() -> void:
	if busy and request != null:
		request.cancel_request()
	busy = false


func _on_request_completed(result: int, response_code: int, headers: PackedStringArray, body: PackedByteArray) -> void:
	busy = false
	var saved_to := target_path
	target_path = ""

	if result != HTTPRequest.RESULT_SUCCESS:
		var reason := "download failed (result %d, http %d)" % [result, response_code]
		Log.warn(reason, "StoryDownloader")
		finished.emit(false, saved_to, reason)
		return
	if response_code < 200 or response_code >= 300:
		var reason := "download rejected with http %d" % response_code
		Log.warn(reason, "StoryDownloader")
		finished.emit(false, saved_to, reason)
		return

	# When download_file was honoured, body is empty; otherwise persist it ourselves.
	if saved_to.is_empty():
		finished.emit(false, "", "no target path was set for the download")
		return
	if body.size() > 0 and not FileAccess.file_exists(saved_to):
		var file := FileAccess.open(saved_to, FileAccess.WRITE)
		if file == null:
			finished.emit(false, saved_to, "could not write %s" % saved_to)
			return
		file.store_buffer(body)
		file.close()

	Log.info("Download complete: %s (%d bytes)" % [saved_to, body.size()], "StoryDownloader")
	finished.emit(true, saved_to, "")


func _on_body_received(received: int, total: int) -> void:
	progress.emit(received, total)