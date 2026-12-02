extends PuzzleBase
## "Type the word you can read."
##
## Answer type: string. Case and spacing are normalised by AnswerChecker (`case_insensitive`
## and `trim` default to true) so "Lygten", "lygten " and "LYGTEN" all pass.

func _configure_step() -> void:
	name = "TextEntryPuzzle"
	input_field.max_length = 40
	input_field.placeholder_text = tr("PUZZLE_TYPE_ANSWER_PLACEHOLDER")
	prompt_label.text = Session.text(String(step.puzzle_setting("prompt_id", "")))
	var clue: Dictionary = step.clue
	var note_id := String(clue.get("note_id", ""))
	if not note_id.is_empty():
		ask_label.text = Session.text(note_id)
		ask_label.visible = true
	var target_id := String(clue.get("target", ""))
	if not target_id.is_empty():
		var bearing: Dictionary = Sensors.relative_bearing(target_id)
		if bool(bearing.get("ok", false)) and bool(bearing.get("has_device_heading", false)):
			ask_label.text = "%s\n%s" % [ask_label.text, _direction_text(float(bearing["turn_degrees"]))]


func read_answer() -> Variant:
	return input_field.text.strip_edges()


func _direction_text(turn_degrees: float) -> String:
	var magnitude := absf(turn_degrees)
	if magnitude < 15.0:
		return tr("PUZZLE_DIRECTION_AHEAD")
	var side := tr("PUZZLE_DIRECTION_LEFT") if turn_degrees < 0.0 else tr("PUZZLE_DIRECTION_RIGHT")
	if magnitude > 120.0:
		return "%s (%s)" % [tr("PUZZLE_DIRECTION_BEHIND"), side]
	return tr("PUZZLE_DIRECTION_STEPS") % [side, int(round(magnitude / 45.0))]