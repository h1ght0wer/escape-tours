extends PuzzleBase
## "Count something real, type the number."
##
## Answer type: integer. The keypad is requested from the OS when the platform supports a
## virtual keyboard type hint, and the answer is parsed defensively because players type
## "9 " or "nine" on a phone.

const MAX_DIGITS := 6

var number_buttons: HBoxContainer


func _configure_step() -> void:
	name = "CountEntryPuzzle"
	input_field.custom_minimum_size = Vector2(320, UiMetrics.FIELD_HEIGHT)
	# The virtual keyboard hint is a mobile-only nicety, so it is applied defensively:
	# a build that cannot express it must still play the puzzle.
	_request_numeric_keyboard()
	input_field.max_length = MAX_DIGITS
	prompt_label.text = Session.text(String(step.puzzle_setting("prompt_id", "")))
	apply_clue_text()
	_build_quick_digits()


func read_answer() -> Variant:
	var raw := input_field.text.strip_edges()
	if raw.is_valid_int():
		return int(raw)
	return raw


func apply_clue_text() -> void:
	var clue: Dictionary = step.clue
	var ask_id := String(clue.get("ask_id", ""))
	if ask_id.is_empty():
		return
	ask_label.text = Session.text(ask_id)
	ask_label.visible = true


func _build_quick_digits() -> void:
	number_buttons = HBoxContainer.new()
	number_buttons.add_theme_constant_override("separation", UiMetrics.GAP_SMALL)
	column_for_digits().add_child(number_buttons)
	for digit in range(0, 10):
		var digit_button := UiStyle.button(str(digit))
		digit_button.custom_minimum_size = Vector2(84, UiMetrics.BUTTON_HEIGHT)
		digit_button.pressed.connect(_on_digit.bind(str(digit)))
		number_buttons.add_child(digit_button)


func column_for_digits() -> VBoxContainer:
	# The digits go under the text field, inside the panel built by PuzzleBase.
	return input_field.get_parent() as VBoxContainer


func _on_digit(digit: String) -> void:
	# max_length only constrains typed input, so the assembled text is clamped as well.
	input_field.text = (input_field.text + digit).substr(0, MAX_DIGITS)


## Asks the platform for a numeric keypad. Guarded on both the setter and the constant,
## because that constant has moved between engine versions - an unavailable keyboard hint
## must never stop a puzzle from being playable.
func _request_numeric_keyboard() -> void:
	if not input_field.has_method("set_virtual_keyboard_type"):
		return
	var keyboard_type := _numeric_keyboard_type()
	if keyboard_type < 0:
		return
	input_field.call("set_virtual_keyboard_type", keyboard_type)


## LineEdit.KEYBOARD_TYPE_NUMBER, looked up through ClassDB (this engine has
## class_get_integer_constant; the older class_get_class_constant does not exist).
func _numeric_keyboard_type() -> int:
	if not ClassDB.class_has_integer_constant("LineEdit", "KEYBOARD_TYPE_NUMBER"):
		return -1
	return int(ClassDB.class_get_integer_constant("LineEdit", "KEYBOARD_TYPE_NUMBER"))