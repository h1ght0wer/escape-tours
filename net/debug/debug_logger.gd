extends Node
## The client half of verbose debug logging (autoload name: `DebugLogger`).
##
## While the `verbose_debug_logging` setting is on (Settings -> developer section), every control
## press and every local log line is shipped to the relay, where it is buffered for the monitor's
## /debug.json endpoint (docs/ops/monitoring.md). Off by default: this is a debugging aid, not a
## player feature, and the flood it generates is deliberate.
##
## Two capture hooks, both central - no per-widget wiring:
##
## - `Log.logged` (engine/diagnostics/log.gd) sees every line the app logs at or above its
##   threshold.
## - `_input()` on this autoload sees every input event before the viewport handles it; on a press,
##   the control under the pointer is the one that was pressed. That covers Button, CheckButton
##   and anything derived from them, wherever it is instantiated (ui/, main/, engine/). The
##   hovered-control lookup is deferred to `_process` so touch taps resolve too: the viewport
##   updates its hover state while processing the event, after `_input` has run.
##
## Events are queued and flushed a few per second, so a busy screen cannot blow through the
## relay's guard rate limit (net/server/guard.gd) and get the peer refused outright. The queue
## is bounded: when it overflows, the oldest events are dropped and counted in `stats()`.


## How many events may wait for a flush. Bounded so a long disconnect cannot grow the queue
## without limit; the oldest entries are dropped past this.
const MAX_QUEUE := 64
## Seconds between flushes, and how many events may leave per flush. Four per second stays well
## inside the relay guard's inbound rate limit even alongside gameplay traffic.
const FLUSH_INTERVAL := 1.0
const MAX_PER_FLUSH := 4

var enabled := false

var _queue: Array[Dictionary] = []
var _sent := 0
var _dropped := 0
var _flush_wait := 0.0
## Set by `_input` on a press; resolved against the hover state once the viewport has processed
## the event (see `_capture_pressed_control`).
var _pending_press := false


func _ready() -> void:
	enabled = bool(Settings.get_value("verbose_debug_logging", false))
	Settings.setting_changed.connect(_on_setting_changed)
	Log.logged.connect(_on_log_line)


func _process(delta: float) -> void:
	if _pending_press:
		_pending_press = false
		_capture_pressed_control()
	if _queue.is_empty():
		return
	_flush_wait -= delta
	if _flush_wait > 0.0:
		return
	_flush_wait = FLUSH_INTERVAL
	_flush()


## Every input event passes through here first, before the viewport hands it to the GUI. Only the
## press half of a click/tap is interesting; the hover lookup happens a frame later, in `_process`.
func _input(event: InputEvent) -> void:
	if not enabled:
		return
	var is_press := false
	if event is InputEventMouseButton:
		is_press = (event as InputEventMouseButton).pressed
	elif event is InputEventScreenTouch:
		is_press = (event as InputEventScreenTouch).pressed
	if is_press:
		_pending_press = true


func _on_setting_changed(key: String, value: Variant) -> void:
	if key != "verbose_debug_logging":
		return
	_set_enabled(bool(value))


func _set_enabled(new_enabled: bool) -> void:
	if enabled == new_enabled:
		return
	enabled = new_enabled
	if not enabled:
		# Turning the flood off means the queued events never leave; dropping them is the point.
		_queue.clear()


func _flush() -> void:
	var sent_now := 0
	while not _queue.is_empty() and sent_now < MAX_PER_FLUSH:
		if not Net.is_connected_to_server():
			# Not connected: the events wait in the bounded queue. MAX_QUEUE is what keeps a long
			# disconnect from growing it without limit.
			return
		var event: Dictionary = _queue.pop_front()
		if Net.send(String(event["type"]), event["payload"] as Dictionary) == OK:
			_sent += 1
		else:
			_dropped += 1
		sent_now += 1


func _enqueue(type: String, payload: Dictionary) -> void:
	_queue.append({"type": type, "payload": payload})
	while _queue.size() > MAX_QUEUE:
		_queue.pop_front()
		_dropped += 1


## The pressed control, identified by its label when it has one and by its node name/class
## otherwise. The screen path rides along so the relay can tell which screen a press came from.
func _capture_pressed_control() -> void:
	var control := get_viewport().gui_get_hovered_control()
	if control is BaseButton:
		var button := control as BaseButton
		var label: String = String(button.text)
		if label.is_empty():
			label = String(button.name)
		if label.is_empty():
			label = button.get_class()
		_enqueue(NetMsg.TYPE_DEBUG_CLICK, {
			"name": label,
			"path": Router.current_path(),
			"version": AppVersion.current(),
		})


func _on_log_line(level: int, message: String, context: String) -> void:
	if not enabled:
		return
	_enqueue(NetMsg.TYPE_DEBUG_LOG, {
		"level": level,
		"message": message,
		"context": context,
		"version": AppVersion.current(),
	})


## What the pipeline has done so far, for a check or a diagnostic screen.
func stats() -> Dictionary:
	return {"enabled": enabled, "queued": _queue.size(), "sent": _sent, "dropped": _dropped}