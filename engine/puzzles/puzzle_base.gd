class_name PuzzleBase
extends VBoxContainer
## Base for puzzle input UIs.
##
## A puzzle view never decides whether an answer is right - it collects an answer and
## emits it. engine/story/answer_checker.gd checks it against the step's `verify` block.
## That keeps puzzle UIs interchangeable and lets the same step be checked headless in CI.

signal answer_submitted(answer: Variant)
signal dismissed

var step: StoryStep = null
var prompt_label: Label
var ask_label: Label
var input_field: LineEdit
var submit_button: Button
var feedback_label: Label


func configure(new_step: StoryStep) -> void:
	step = new_step
	_build_input()
	_configure_step()


## Override to customise the input widget (numeric pad, choices, sequence slots...).
func _configure_step() -> void:
	pass


func show_feedback(ok: bool, message: String) -> void:
	feedback_label.text = message
	feedback_label.visible = not message.is_empty()
	feedback_label.add_theme_color_override("font_color", UiStyle.GOOD if ok else UiStyle.BAD)


func clear_feedback() -> void:
	feedback_label.text = ""
	feedback_label.visible = false


func focus_input() -> void:
	if input_field != null:
		input_field.grab_focus()


## Override when the answer is not a plain string (a number, a list of taps...).
func read_answer() -> Variant:
	return input_field.text


func _submit() -> void:
	answer_submitted.emit(read_answer())


func _build_input() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL

	var layout := VBoxContainer.new()
	layout.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	layout.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(layout)

	var panel := UiStyle.panel()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	layout.add_child(panel)

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", UiMetrics.GAP)
	panel.add_child(column)

	prompt_label = UiStyle.label(String(step.puzzle_setting("prompt_text", "")) if step != null else "", UiMetrics.FONT_H2)
	column.add_child(prompt_label)

	ask_label = UiStyle.muted("")
	ask_label.visible = false
	column.add_child(ask_label)

	input_field = UiStyle.text_field(tr("PUZZLE_ANSWER_PLACEHOLDER"))
	input_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	input_field.text_submitted.connect(func(_text: String) -> void: _submit())
	column.add_child(input_field)

	submit_button = UiStyle.button(tr("PUZZLE_SUBMIT"), true)
	submit_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	submit_button.pressed.connect(_submit)
	column.add_child(submit_button)

	feedback_label = UiStyle.body("")
	feedback_label.visible = false
	column.add_child(feedback_label)
