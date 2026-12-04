class_name PuzzleHost
extends VBoxContainer
## Instantiates the puzzle view that PuzzleRegistry maps to a step's `puzzle.type`.
##
## The play screen never knows which puzzle type a step uses; it hands the step to this
## host and receives an answer back. Signals are wired through has_signal()/connect()
## because the concrete view is loaded by path at runtime.

signal answer_submitted(answer: Variant)

var current_step: StoryStep = null
var current_view: Control = null
var fallback_label: Label = null


func _ready() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL


func show_step(step: StoryStep) -> void:
	_clear()
	if step == null or not step.is_puzzle():
		return

	current_step = step
	var scene_path := PuzzleRegistry.scene_path(step.puzzle_type)
	if scene_path.is_empty() or not ResourceLoader.exists(scene_path):
		show_problem("This story uses puzzle type '%s', which this build does not have." % step.puzzle_type)
		return

	var view: Control = (ResourceLoader.load(scene_path) as PackedScene).instantiate()
	view.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if view.has_method("configure"):
		view.call("configure", step)
	if view.has_signal("answer_submitted"):
		view.connect("answer_submitted", Callable(self, "_on_view_answer"))
	add_child(view)
	current_view = view


func show_problem(text: String) -> void:
	clear_step()
	fallback_label = UiStyle.label(text, UiMetrics.FONT_BODY, UiStyle.BAD)
	add_child(fallback_label)


## Narrative/confirm steps show no input widget at all.
func clear_step() -> void:
	_clear()


func show_feedback(ok: bool, message: String) -> void:
	if current_view != null and current_view.has_method("show_feedback"):
		current_view.call("show_feedback", ok, message)
	elif fallback_label != null:
		fallback_label.text = message


func clear_input() -> void:
	if current_view != null and current_view.has_method("clear_feedback"):
		current_view.call("clear_feedback")


func focus_input() -> void:
	if current_view != null and current_view.has_method("focus_input"):
		current_view.call("focus_input")


func _clear() -> void:
	if current_view != null and is_instance_valid(current_view):
		current_view.queue_free()
	current_view = null
	if fallback_label != null and is_instance_valid(fallback_label):
		fallback_label.queue_free()
	fallback_label = null
	current_step = null


func _on_view_answer(answer: Variant) -> void:
	answer_submitted.emit(answer)