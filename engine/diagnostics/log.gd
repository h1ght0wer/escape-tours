extends Node
## Central logging singleton (autoload name: `Log`).
##
## Every layer of the game logs through here instead of calling `print()` so that
## a player-facing "share diagnostics" action can export a single ring buffer.
## Stories are authored outside of Godot, so a bad story file must produce a
## readable, copy-pasteable error rather than a crash.

enum Level { DEBUG, INFO, WARN, ERROR }

const MAX_ENTRIES := 400
const LOG_DIR := "user://logs"
const LOG_FILE := "user://logs/latest.log"

var threshold: int = Level.DEBUG
var entries: Array[Dictionary] = []


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(LOG_DIR)
	info("Log ready (platform=%s)" % OS.get_name())


func debug(message: String, context: String = "") -> void:
	_log(Level.DEBUG, message, context)


func info(message: String, context: String = "") -> void:
	_log(Level.INFO, message, context)


func warn(message: String, context: String = "") -> void:
	_log(Level.WARN, message, context)


func error(message: String, context: String = "") -> void:
	_log(Level.ERROR, message, context)


func set_threshold(new_threshold: int) -> void:
	threshold = new_threshold


## Records a problem that came from a hand-authored story file.
func story_problem(story_id: String, problem: String) -> void:
	warn(problem, "story '%s'" % story_id)


func dump() -> String:
	var lines: PackedStringArray = []
	for entry: Dictionary in entries:
		var stamp := Time.get_datetime_string_from_unix_time(entry["time"], true)
		lines.append("%s [%s] %s: %s" % [stamp, _level_name(entry["level"]), entry["context"], entry["message"]])
	return "\n".join(lines)


## Writes the ring buffer to user://logs/latest.log so it can be attached to a bug report.
func save_to_file() -> bool:
	var file := FileAccess.open(LOG_FILE, FileAccess.WRITE)
	if file == null:
		error("Could not open %s for writing (%s)" % [LOG_FILE, error_string(FileAccess.get_open_error())], "Log")
		return false
	file.store_string(dump())
	file.flush()
	return true


func _log(level: int, message: String, context: String) -> void:
	if level < threshold:
		return
	var entry: Dictionary = {
		"time": Time.get_unix_time_from_system(),
		"level": level,
		"message": message,
		"context": context,
	}
	entries.append(entry)
	if entries.size() > MAX_ENTRIES:
		entries.pop_front()

	var prefix := _level_name(level)
	if context.is_empty():
		print("%s: %s" % [prefix, message])
	else:
		print("%s: %s: %s" % [prefix, context, message])


func _level_name(level: int) -> String:
	match level:
		Level.DEBUG:
			return "DEBUG"
		Level.INFO:
			return "INFO"
		Level.WARN:
			return "WARN"
		_:
			return "ERROR"