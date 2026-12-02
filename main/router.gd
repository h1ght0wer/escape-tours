extends Node
## Screen stack and back navigation (autoload name: `Router`).
##
## Screens are pushed into a container inside a single persistent Main scene rather than
## swapping run/main_scene with change_scene_to_file(). That keeps the Main scene (and its
## lifecycle handler, audio, and any long-lived nodes) alive for the whole session, gives
## a real back stack for the Android back gesture, and makes a screen transition a plain
## add/remove_child instead of a scene reload.

const TRANSITION_SECONDS := 0.16

signal screen_entered(path: String)
signal screen_exited(path: String)

var container: Control = null
var stack: Array[Dictionary] = []
var load_error: String = ""

## Screens whose fade-out animation is still running. Kept here so an abrupt quit can
## free them synchronously instead of leaving half-faded controls behind at exit.
var _fading: Array[Control] = []

## Tweens this router started (fade-in and fade-out), so a quit can kill them before the
## screens they point at disappear.
var _screen_tweens: Array[Tween] = []


func bind_container(p_container: Control) -> void:
	container = p_container
	stack.clear()


func is_bound() -> bool:
	return container != null and is_instance_valid(container)


func push(path: String, params: Dictionary = {}) -> Control:
	var screen := _open(path, params)
	if screen == null:
		return null
	stack.append({"path": path, "screen": screen, "params": params})
	screen_entered.emit(path)
	return screen


## Replaces the top of the stack (used for "menu -> story browser -> play" flows where
## going back should not land on an intermediate screen again).
func replace(path: String, params: Dictionary = {}) -> Control:
	if not stack.is_empty():
		_close_top()
	return push(path, params)


## Replaces the whole stack, e.g. entering play from the lobby.
func replace_all(path: String, params: Dictionary = {}) -> Control:
	while not stack.is_empty():
		_close_top()
	return push(path, params)


func pop() -> bool:
	if stack.is_empty():
		return false
	_close_top()
	return not stack.is_empty()


func can_go_back() -> bool:
	return stack.size() > 1


func depth() -> int:
	return stack.size()


func current_path() -> String:
	if stack.is_empty():
		return ""
	return String(stack[stack.size() - 1]["path"])


func current_screen() -> Control:
	if stack.is_empty():
		return null
	return stack[stack.size() - 1]["screen"]


func current_params() -> Dictionary:
	if stack.is_empty():
		return {}
	return (stack[stack.size() - 1] as Dictionary).get("params", {})


func clear() -> void:
	while not stack.is_empty():
		_close_top()
	finish_fading()


## Called by the lifecycle handler on quit: finishes pending fades synchronously.
## Called by the lifecycle handler on quit: kills pending tweens first, so no animation tries
## to touch a screen that is about to disappear.
func finish_fading() -> void:
	for tween: Tween in _screen_tweens:
		if tween != null and tween.is_valid():
			tween.kill()
	_screen_tweens.clear()

	for screen: Control in _fading:
		if screen != null and is_instance_valid(screen):
			screen.free()
	_fading.clear()


func _open(path: String, params: Dictionary) -> Control:
	load_error = ""
	if not is_bound():
		# In the app this means App.bootstrap() was skipped, which is a bug. Headless tools
		# (tests/, tools/) use the autoloads without a UI, so it is a warning rather than an
		# error - callers still get load_error and a null screen.
		load_error = "Router has no screen container (App.bootstrap was not called)"
		Log.warn(load_error, "Router")
		return null

	if not ResourceLoader.exists(path):
		load_error = "screen not found: %s" % path
		Log.error(load_error, "Router")
		return null

	var packed: PackedScene = ResourceLoader.load(path)
	if packed == null:
		load_error = "could not load screen: %s" % path
		Log.error(load_error, "Router")
		return null

	var screen: Control = packed.instantiate()
	if screen == null:
		load_error = "screen did not instantiate: %s" % path
		Log.error(load_error, "Router")
		return null

	# Params must be set before the screen's _ready builds its UI.
	if screen.has_method("set_params"):
		screen.call("set_params", params)

	container.add_child(screen)

	if bool(Settings.get_value("motion_effects", true)):
		screen.modulate.a = 0.0
		var tween := create_tween()
		_screen_tweens.append(tween)
		tween.tween_property(screen, "modulate:a", 1.0, TRANSITION_SECONDS)
	# Keep the newest screen on top of anything already in the container.
	screen.move_to_front()
	return screen


func _close_top() -> void:
	var entry: Dictionary = stack.pop_back()
	var path := String(entry["path"])
	var screen: Control = entry["screen"]
	screen_exited.emit(path)
	if screen == null or not is_instance_valid(screen):
		return
	if bool(Settings.get_value("motion_effects", true)):
		_fading.append(screen)
		var tween := create_tween()
		_screen_tweens.append(tween)
		tween.tween_property(screen, "modulate:a", 0.0, TRANSITION_SECONDS)
		# Bound by instance id, not by node: the callback can arrive after finish_fading()
		# already freed the screen, and a freed node cannot be passed as an argument.
		tween.tween_callback(_finish_screen.bind(screen.get_instance_id()))
	else:
		_finish_screen(screen.get_instance_id())


## Accepts an instance id so a late callback can never be handed a freed node.
func _finish_screen(screen_id: int) -> void:
	var screen := _take_fading(screen_id)
	if screen != null and is_instance_valid(screen):
		screen.queue_free()


func _take_fading(screen_id: int) -> Control:
	for index in range(_fading.size() - 1, -1, -1):
		var candidate: Control = _fading[index]
		if candidate == null or not is_instance_valid(candidate):
			# Already freed by a quit; it can never be finished again.
			_fading.remove_at(index)
			continue
		if candidate.get_instance_id() == screen_id:
			_fading.remove_at(index)
			return candidate
	return null