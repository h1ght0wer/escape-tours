class_name PhotoCapture
extends RefCounted
## Writes photo evidence for `photo_task` style steps into user://photos/.
##
## The native passthrough path (CameraTexture/CameraFeed on Android/iOS, plus the
## CAMERA permission and the iOS `NSCameraUsageDescription` key) is wired in milestone
## M3/M4 behind the provider interface. Until then `simulate()` produces a real PNG so
## the whole step flow — capture, store, show, relay — is testable on desktop.

const PHOTO_DIR := "user://photos"


static func ensure_dir() -> bool:
	var error := DirAccess.make_dir_recursive_absolute(PHOTO_DIR)
	if error != OK:
		push_warning("Could not create %s (%s)" % [PHOTO_DIR, error_string(error)])
		return false
	return true


## Produces a placeholder photo file. Returns the same Dictionary shape a provider
## returns from capture_photo() so callers do not care which one produced it.
static func simulate(target_dir: String = PHOTO_DIR, width: int = 720, height: int = 720) -> Dictionary:
	if not ensure_dir():
		return {"ok": false, "reason": "could not create photo directory"}

	var file_name := "photo_%s.png" % _stamp()
	var path := target_dir.path_join(file_name)
	if target_dir.begins_with("user://") or target_dir.begins_with("res://"):
		pass
	elif target_dir.is_empty():
		path = PHOTO_DIR + "/" + file_name

	var image := Image.create(width, height, false, Image.FORMAT_RGBA8)
	image.fill(Color(0.13, 0.22, 0.30, 1.0))
	# A visible marker so a test screenshot proves the file was generated now.
	for x in range(0, width, 8):
		image.set_pixel(x, clampi(height / 2, 0, height - 1), Color(0.95, 0.85, 0.45, 1.0))

	var error := image.save_png(path)
	if error != OK:
		return {"ok": false, "reason": "could not save %s (%s)" % [path, error_string(error)]}

	return {"ok": true, "path": path, "simulated": true, "width": width, "height": height}


static func save_image(image: Image, target_dir: String = PHOTO_DIR) -> Dictionary:
	if image == null or image.is_empty():
		return {"ok": false, "reason": "no image data"}
	if not ensure_dir():
		return {"ok": false, "reason": "could not create photo directory"}
	var path := target_dir.path_join("photo_%s.png" % _stamp())
	var error := image.save_png(path)
	if error != OK:
		return {"ok": false, "reason": "could not save %s (%s)" % [path, error_string(error)]}
	return {"ok": true, "path": path, "simulated": false, "width": image.get_width(), "height": image.get_height()}


static func list_photos() -> PackedStringArray:
	var paths: PackedStringArray = []
	if not DirAccess.dir_exists_absolute(PHOTO_DIR):
		return paths
	var dir := DirAccess.open(PHOTO_DIR)
	if dir == null:
		return paths
	dir.list_dir_begin()
	var file_name := dir.get_next()
	while not file_name.is_empty():
		if not dir.current_is_dir() and file_name.ends_with(".png"):
			paths.append(PHOTO_DIR.path_join(file_name))
		file_name = dir.get_next()
	dir.list_dir_end()
	paths.sort()
	return paths


static func _stamp() -> String:
	return str(int(Time.get_unix_time_from_system())) + "_%03d" % (Time.get_ticks_msec() % 1000)