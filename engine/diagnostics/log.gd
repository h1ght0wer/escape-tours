extends Node
## Central logging singleton (autoload name: `Log`).
##
## Every layer of the game logs through here instead of calling `print()` so that
## a player-facing "share diagnostics" action can export a single ring buffer.
## Stories are authored outside of Godot, so a bad story file must produce a
## readable, copy-pasteable error rather than a crash.
##
## Two files, because they answer two different questions (OI-20):
##
## - `user://logs/latest.log` is the export - written by *Save diagnostics*, by a run that ends on the
##   problem screen, and by a clean quit. It only exists because somebody asked for it.
## - `user://logs/run-<n>.log` is the witness - written by itself, every `FLUSH_SECONDS` while anything is
##   pending and immediately on any `Log.error()`, for the last few runs the device saw. The run that
##   crashes is the run that cannot ask for a log, which is why this one does not wait to be asked.

enum Level { DEBUG, INFO, WARN, ERROR }

## Emitted on every error() so a connected phone can offer its problems back to the relay
## (net/client/net_client.gd -> client_error -> docs/ops/monitoring.md).
signal error_logged(message: String, context: String)

## Emitted on every line that clears the threshold, so the verbose debug pipeline
## (net/debug/debug_logger.gd) can ship the app's own log to the relay while a developer has
## verbose logging switched on. Silent while the setting is off: the pipeline is the only listener.
signal logged(level: int, message: String, context: String)

const MAX_ENTRIES := 400
const LOG_DIR := "user://logs"
const LOG_FILE := "user://logs/latest.log"
const RUN_LOG_PREFIX := "run-"
## How many earlier runs keep a log. Enough to answer "what happened the last time this crashed", few
## enough that a phone does not fill up with them (OI-20).
const MAX_RUN_LOGS := 5
## How long a line may sit in the ring buffer before this run's log is rewritten. A crash loses at most
## this much, and a normal session is not rewriting a file every frame (OI-20).
const FLUSH_SECONDS := 20.0

var threshold: int = Level.DEBUG
var entries: Array[Dictionary] = []
## This session's rolling log: `user://logs/run-<n>.log`. Written on its own, without anyone asking,
## which is the whole point - the run that crashes is the run that cannot ask (OI-20).
var run_log: String = ""
var flush_seconds: float = FLUSH_SECONDS

var _run_header: String = ""
var _flush_wait: float = 0.0
var _dirty := false


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(LOG_DIR)
	begin_run()
	info("Log ready (platform=%s)" % OS.get_name())


## A log is only a witness if it is written while the app is still running. `flush_seconds` is the
## interval; `error()` and a pause cut in ahead of it.
func _process(delta: float) -> void:
	if not _dirty:
		return
	_flush_wait -= delta
	if _flush_wait <= 0.0:
		flush_to_run_log()


func debug(message: String, context: String = "") -> void:
	_log(Level.DEBUG, message, context)


func info(message: String, context: String = "") -> void:
	_log(Level.INFO, message, context)


func warn(message: String, context: String = "") -> void:
	_log(Level.WARN, message, context)


func error(message: String, context: String = "") -> void:
	_log(Level.ERROR, message, context)
	# An error is the line a later reader wants, and it is often the last one written. Flushing here is
	# what keeps a crash that follows it from taking the reason with it (OI-20).
	flush_to_run_log()
	# The reporting path: emitted after the flush, so the local witness exists even if a listener
	# misbehaves, and the line is durable before anyone reacts to it.
	error_logged.emit(message, context)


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


## Starts this session's rolling log - `user://logs/run-<n>.log` - and drops the oldest ones past
## `MAX_RUN_LOGS`. Called once at boot; a check calls it again to prove the rolling rule (OI-20).
func begin_run() -> String:
	var number := _next_run_number()
	_run_header = "# run %d started %s\n" % [
		number,
		Time.get_datetime_string_from_unix_time(Time.get_unix_time_from_system(), true),
	]
	run_log = LOG_DIR.path_join("%s%d.log" % [RUN_LOG_PREFIX, number])
	if not _write_run_log():
		run_log = ""
		return ""
	_prune_run_logs()
	_dirty = true
	_flush_wait = flush_seconds
	return run_log


## Rewrites this run's log with what the ring buffer holds. `latest.log` stays the file a player sends;
## the run logs are the ones that outlive the run that wrote them (OI-20).
func flush_to_run_log() -> bool:
	if run_log.is_empty():
		return false
	if not _write_run_log():
		return false
	_dirty = false
	_flush_wait = flush_seconds
	return true


## Shortens or lengthens the periodic flush. A check uses this to prove the timer flushes at all instead
## of waiting out `FLUSH_SECONDS`.
func set_flush_interval(seconds: float) -> void:
	flush_seconds = maxf(0.001, seconds)
	_flush_wait = flush_seconds
	_dirty = true


func run_log_path() -> String:
	return run_log


## Every run log this device still holds, oldest first. Sorted by the run number rather than by name,
## because "run-10.log" is newer than "run-2.log" and a name sort says otherwise.
func run_log_files() -> PackedStringArray:
	var numbers: Array[int] = []
	var by_number: Dictionary = {}
	var dir := DirAccess.open(LOG_DIR)
	if dir == null:
		return []
	dir.list_dir_begin()
	var entry := dir.get_next()
	while not entry.is_empty():
		if not dir.current_is_dir() and entry.begins_with(RUN_LOG_PREFIX) and entry.get_extension() == "log":
			var digits := entry.trim_prefix(RUN_LOG_PREFIX).get_basename()
			if digits.is_valid_int():
				var number := int(digits)
				if not by_number.has(number):
					numbers.append(number)
				by_number[number] = LOG_DIR.path_join(entry)
		entry = dir.get_next()
	dir.list_dir_end()
	numbers.sort()
	var paths: PackedStringArray = []
	for number: int in numbers:
		paths.append(String(by_number[number]))
	return paths


func _next_run_number() -> int:
	var files := run_log_files()
	if files.is_empty():
		return 1
	return int(files[files.size() - 1].get_file().trim_prefix(RUN_LOG_PREFIX).get_basename()) + 1


func _prune_run_logs() -> void:
	# A plain Array rather than the PackedStringArray `run_log_files()` returns: this engine build has no
	# `pop_front()` on it (ADR-0013), and dropping the oldest entry is the whole job here.
	var files: Array[String] = []
	for path: String in run_log_files():
		files.append(path)
	while files.size() > MAX_RUN_LOGS:
		var oldest: String = files[0]
		files.remove_at(0)
		if oldest == run_log:
			continue
		var error := DirAccess.remove_absolute(oldest)
		if error != OK:
			push_warning("Could not remove the old run log %s (%s)" % [oldest, error_string(error)])


func _write_run_log() -> bool:
	var file := FileAccess.open(run_log, FileAccess.WRITE)
	if file == null:
		push_warning("Could not open %s for writing (%s)" % [run_log, error_string(FileAccess.get_open_error())])
		return false
	file.store_string(_run_header + dump() + "\n")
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
	_dirty = true

	var prefix := _level_name(level)
	if context.is_empty():
		print("%s: %s" % [prefix, message])
	else:
		print("%s: %s: %s" % [prefix, context, message])

	# After the local witness exists, so a listener that misbehaves cannot lose the line.
	logged.emit(level, message, context)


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