class_name SensorDebugPanel
extends VBoxContainer
## Developer-only panel that stands the simulated phone somewhere else, so location gameplay can be
## played by hand on a PC: no phone, no GPS plugin, no story change.
##
## Three rules decide its shape (guidelines §8, ADR-0007):
## - gameplay asks capability questions, so this panel only moves the simulated provider and reports
##   what the gates then measure. It never invents a reading for a phone that is answering GPS itself:
##   when the mock provider is not the one answering, the controls are disabled and it says so.
## - it is built only when `DevConfig.is_enabled()`, and the play screen decides whether to build it
##   at all - nothing here is reachable from a release build or from a player's normal path.
## - every distance is metres through `GeoMath`, because that is what a gate measures. Nudging by
##   degrees would move the phone 111 km per metre.
##
## It is a widget owned by the play screen, not a screen: opening it must not move the group out of
## the step it is standing on (ADR-0005, OI-05).

const NUDGE_OPTIONS: Array[Dictionary] = [
	{"key": "DEBUG_STEP_1M", "metres": 1.0},
	{"key": "DEBUG_STEP_10M", "metres": 10.0},
	{"key": "DEBUG_STEP_100M", "metres": 100.0},
	{"key": "DEBUG_STEP_1KM", "metres": 1000.0},
]
const STEPS_PER_PRESS := 100

var toggle_button: Button
var readout_label: Label
var body: VBoxContainer
var state_label: Label
var gate_label: Label
var latitude_field: LineEdit
var longitude_field: LineEdit
var accuracy_field: LineEdit
var move_button: Button
var step_options: OptionButton
var north_button: Button
var south_button: Button
var east_button: Button
var west_button: Button
var keys_note_label: Label
var targets_box: VBoxContainer
var heading_field: LineEdit
var face_button: Button
var steps_label: Label
var add_steps_button: Button
var zero_steps_button: Button
var fix_toggle: CheckButton
var remember_button: Button
var forget_button: Button
var feedback_label: Label

var _expanded := false
var _target_ids: PackedStringArray = []
var _gate_target_id := ""
var _gate_radius := 0.0


func _ready() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_build()
	refresh()


func _build() -> void:
	var panel := UiStyle.panel()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(panel)

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", UiMetrics.GAP_SMALL)
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.add_child(column)

	toggle_button = UiStyle.quiet_button(tr("DEBUG_TITLE"))
	toggle_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	toggle_button.pressed.connect(_on_toggle_pressed)
	column.add_child(toggle_button)

	readout_label = UiStyle.muted("")
	readout_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_child(readout_label)

	body = VBoxContainer.new()
	body.visible = false
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", UiMetrics.GAP_SMALL)
	column.add_child(body)

	state_label = UiStyle.label("", UiMetrics.FONT_SMALL, UiStyle.ACCENT)
	body.add_child(state_label)

	gate_label = UiStyle.muted("")
	body.add_child(gate_label)

	_build_position_block()
	_build_nudge_block()
	_build_targets_block()
	_build_heading_and_steps_block()
	_build_fix_and_save_block()

	feedback_label = UiStyle.muted("")
	feedback_label.visible = false
	body.add_child(feedback_label)


func _build_position_block() -> void:
	body.add_child(UiStyle.label(tr("DEBUG_MOVE_HEADER"), UiMetrics.FONT_H2))

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", UiMetrics.GAP_SMALL)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_child(row)

	latitude_field = UiStyle.text_field(tr("DEBUG_LATITUDE"))
	latitude_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(latitude_field)

	longitude_field = UiStyle.text_field(tr("DEBUG_LONGITUDE"))
	longitude_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(longitude_field)

	accuracy_field = UiStyle.text_field(tr("DEBUG_ACCURACY"))
	accuracy_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(accuracy_field)

	move_button = UiStyle.button(tr("DEBUG_MOVE"))
	move_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	move_button.pressed.connect(_on_move_pressed)
	body.add_child(move_button)


func _build_nudge_block() -> void:
	body.add_child(UiStyle.label(tr("DEBUG_STEP_DISTANCE"), UiMetrics.FONT_H2))

	step_options = OptionButton.new()
	step_options.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	step_options.custom_minimum_size = Vector2(0, UiMetrics.BUTTON_HEIGHT)
	step_options.add_theme_font_size_override("font_size", UiMetrics.FONT_BUTTON)
	for index in range(NUDGE_OPTIONS.size()):
		step_options.add_item(tr(String(NUDGE_OPTIONS[index]["key"])), index)
	step_options.select(1)
	body.add_child(step_options)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", UiMetrics.GAP_SMALL)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_child(row)

	north_button = _add_nudge(row, tr("DEBUG_NORTH"), 1)
	south_button = _add_nudge(row, tr("DEBUG_SOUTH"), -1)
	west_button = _add_nudge(row, tr("DEBUG_WEST"), -2)
	east_button = _add_nudge(row, tr("DEBUG_EAST"), 2)

	keys_note_label = UiStyle.muted(tr("DEBUG_KEYS_NOTE"))
	body.add_child(keys_note_label)


func _add_nudge(row: HBoxContainer, text: String, direction: int) -> Button:
	var node := UiStyle.quiet_button(text)
	node.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	node.pressed.connect(_on_nudge_pressed.bind(direction))
	row.add_child(node)
	return node


func _build_targets_block() -> void:
	body.add_child(UiStyle.label(tr("DEBUG_TARGETS_HEADER"), UiMetrics.FONT_H2))
	targets_box = VBoxContainer.new()
	targets_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	targets_box.add_theme_constant_override("separation", UiMetrics.GAP_SMALL)
	body.add_child(targets_box)


func _build_heading_and_steps_block() -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", UiMetrics.GAP_SMALL)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_child(row)

	heading_field = UiStyle.text_field(tr("DEBUG_HEADING"))
	heading_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	heading_field.text_submitted.connect(_on_heading_submitted)
	row.add_child(heading_field)

	face_button = UiStyle.quiet_button(tr("DEBUG_FACE") % "")
	face_button.pressed.connect(_on_face_pressed)
	row.add_child(face_button)

	steps_label = UiStyle.muted("")
	body.add_child(steps_label)

	var steps_row := HBoxContainer.new()
	steps_row.add_theme_constant_override("separation", UiMetrics.GAP_SMALL)
	steps_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_child(steps_row)

	add_steps_button = UiStyle.quiet_button(tr("DEBUG_ADD_STEPS"))
	add_steps_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_steps_button.pressed.connect(_on_add_steps_pressed)
	steps_row.add_child(add_steps_button)

	zero_steps_button = UiStyle.quiet_button(tr("DEBUG_ZERO_STEPS"))
	zero_steps_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	zero_steps_button.pressed.connect(_on_zero_steps_pressed)
	steps_row.add_child(zero_steps_button)


func _build_fix_and_save_block() -> void:
	fix_toggle = CheckButton.new()
	fix_toggle.text = tr("DEBUG_NO_FIX_TOGGLE")
	fix_toggle.custom_minimum_size = Vector2(0, UiMetrics.BUTTON_HEIGHT)
	fix_toggle.add_theme_font_size_override("font_size", UiMetrics.FONT_BUTTON)
	fix_toggle.toggled.connect(_on_fix_toggled)
	body.add_child(fix_toggle)

	var save_row := HBoxContainer.new()
	save_row.add_theme_constant_override("separation", UiMetrics.GAP_SMALL)
	save_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_child(save_row)

	remember_button = UiStyle.quiet_button(tr("DEBUG_REMEMBER"))
	remember_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	remember_button.pressed.connect(_on_remember_pressed)
	save_row.add_child(remember_button)

	forget_button = UiStyle.quiet_button(tr("DEBUG_FORGET"))
	forget_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	forget_button.pressed.connect(_on_forget_pressed)
	save_row.add_child(forget_button)


# --- What the play screen tells this panel ------------------------------------

## The story being played, so the "stand at" buttons are the places this story actually gates on
## rather than a list a developer tool keeps by hand.
func set_story(story: Story) -> void:
	_target_ids = story.target_ids() if story != null else PackedStringArray()
	_rebuild_target_buttons()


func apply_step(step: StoryStep) -> void:
	_gate_target_id = ""
	_gate_radius = 0.0
	if step == null:
		return
	_gate_target_id = step.target_id()
	if _gate_target_id.is_empty():
		return
	_gate_radius = TargetRegistry.radius_m(_gate_target_id)
	var requires: Variant = step.requires.get("inside_radius", {})
	if requires is Dictionary and (requires as Dictionary).has("radius_m"):
		_gate_radius = float((requires as Dictionary)["radius_m"])


## Every place this story names, for the checks that assert a dev aid offers the story's own targets.
func target_ids_offered() -> PackedStringArray:
	return _target_ids


# --- Public controls (the buttons and the checks use the same ones) ------------

func set_expanded(next_expanded: bool) -> void:
	_expanded = next_expanded
	body.visible = next_expanded
	toggle_button.text = tr("DEBUG_HIDE") if next_expanded else tr("DEBUG_TITLE")


func is_expanded() -> bool:
	return _expanded


func readout_text() -> String:
	return readout_label.text


func gate_text() -> String:
	return gate_label.text


## False when the device itself answers GPS: then this panel has nothing to move, and it says so
## instead of leaving a tester pressing buttons that do nothing.
func inputs_available() -> bool:
	return Sensors.dev_inputs_available()


func nudge(north_m: float, east_m: float) -> bool:
	var moved := Sensors.dev_nudge(north_m, east_m)
	refresh()
	return moved


func move_to(latitude: float, longitude: float, accuracy_m: float) -> bool:
	var moved := Sensors.dev_set_position(latitude, longitude, accuracy_m)
	refresh()
	return moved


# --- Readouts -----------------------------------------------------------------

func refresh() -> void:
	var available := inputs_available()
	var reading := Sensors.current_location()
	var has_fix := bool(reading.get("ok", false))

	if available and has_fix:
		readout_label.text = tr("DEBUG_POSITION") % [
			"%.5f, %.5f" % [float(reading["latitude"]), float(reading["longitude"])],
			GeoMath.format_distance(float(reading.get("accuracy_m", 0.0))),
		]
	elif available:
		readout_label.text = tr("DEBUG_NO_FIX")
	else:
		readout_label.text = tr("DEBUG_DEVICE")

	state_label.text = ""
	if not available:
		state_label.text = tr("DEBUG_DEVICE")
	elif not has_fix:
		state_label.text = tr("DEBUG_NO_FIX")

	_refresh_gate_text()
	_refresh_fields(available, reading)
	_refresh_heading_and_steps()
	_refresh_saved_row(available)
	_apply_available(available)


func _refresh_gate_text() -> void:
	if _gate_target_id.is_empty():
		gate_label.text = tr("DEBUG_NO_GATE")
		return
	var result := Sensors.inside_radius(_gate_target_id, _gate_radius)
	if not bool(result.get("available", false)):
		gate_label.text = tr("DEBUG_GATE_UNAVAILABLE") % String(result.get("reason", "no location reading available"))
		return
	var distance_text := String(result.get("distance_text", GeoMath.format_distance(float(result.get("distance_m", -1.0)))))
	if bool(result["ok"]):
		gate_label.text = tr("DEBUG_AT_TARGET") % [TargetRegistry.label(_gate_target_id), distance_text]
	else:
		gate_label.text = tr("DEBUG_DISTANCE_TO") % [
			TargetRegistry.label(_gate_target_id),
			distance_text,
			GeoMath.format_distance(_gate_radius),
		]


## A tester mid-typing must not have their field rewritten under the cursor.
func _refresh_fields(available: bool, reading: Dictionary) -> void:
	if not available or not bool(reading.get("ok", false)):
		return
	if not latitude_field.has_focus():
		latitude_field.text = "%.6f" % float(reading["latitude"])
	if not longitude_field.has_focus():
		longitude_field.text = "%.6f" % float(reading["longitude"])
	if not accuracy_field.has_focus():
		accuracy_field.text = "%.1f" % float(reading.get("accuracy_m", 0.0))


func _refresh_heading_and_steps() -> void:
	var device_heading := Sensors.heading()
	if bool(device_heading.get("ok", false)) and not heading_field.has_focus():
		heading_field.text = "%.0f" % float(device_heading["degrees"])
	if not _gate_target_id.is_empty():
		face_button.text = tr("DEBUG_FACE") % TargetRegistry.label(_gate_target_id)

	var reading := Sensors.steps()
	if bool(reading.get("ok", false)):
		steps_label.text = tr("DEBUG_STEPS") % str(int(reading["count"]))
	else:
		steps_label.text = tr("DEBUG_STEPS") % "?"


func _refresh_saved_row(available: bool) -> void:
	var reading := Sensors.current_location()
	var wants_no_fix := available and not bool(reading.get("ok", false))
	if fix_toggle.button_pressed == wants_no_fix:
		return
	# Writing the switch from a reading is not a player pressing it, and the switch's own signal would
	# otherwise run the fix toggle and re-measure the gate behind the panel's back.
	_syncing_fix = true
	fix_toggle.set_pressed(wants_no_fix)
	_syncing_fix = false


## Anything that can only act on the simulated provider is disabled when it is not the one answering.
func _apply_available(available: bool) -> void:
	for control: Control in [
		latitude_field, longitude_field, accuracy_field, move_button, step_options,
		north_button, south_button, east_button, west_button, heading_field, face_button,
		add_steps_button, zero_steps_button, fix_toggle, remember_button, forget_button,
	]:
		if control is Button:
			(control as Button).disabled = not available
		elif control is LineEdit:
			(control as LineEdit).editable = available
		elif control is CheckButton:
			(control as CheckButton).disabled = not available
		elif control is OptionButton:
			(control as OptionButton).disabled = not available

	keys_note_label.visible = available and _expanded
	for child: Node in targets_box.get_children():
		var target_button := child as Button
		if target_button != null:
			target_button.disabled = not available


var _syncing_fix := false


# --- What the buttons do ------------------------------------------------------

func _on_toggle_pressed() -> void:
	set_expanded(not _expanded)


func _on_move_pressed() -> void:
	var raw := latitude_field.text.strip_edges() + "," + longitude_field.text.strip_edges()
	if not accuracy_field.text.strip_edges().is_empty():
		raw = raw + "," + accuracy_field.text.strip_edges()
	var parsed: Dictionary = DevConfig.parse_position(raw)
	if not bool(parsed["ok"]):
		_show_feedback(tr("DEBUG_MOVE_FAILED") % raw, false)
		return
	if not move_to(float(parsed["latitude"]), float(parsed["longitude"]), float(parsed["accuracy_m"])):
		_show_feedback(tr("DEBUG_DEVICE"), false)


func _on_nudge_pressed(direction: int) -> void:
	var metres := _step_metres()
	match direction:
		1:
			nudge(metres, 0.0)
		-1:
			nudge(-metres, 0.0)
		-2:
			nudge(0.0, -metres)
		2:
			nudge(0.0, metres)
		_:
			return


func _step_metres() -> float:
	var index := step_options.selected
	if index < 0 or index >= NUDGE_OPTIONS.size():
		return 10.0
	return float(NUDGE_OPTIONS[index]["metres"])


func _on_stand_at(target_id: String) -> void:
	if not Sensors.dev_teleport_to(target_id):
		_show_feedback(tr("DEBUG_DEVICE"), false)
		return
	_show_feedback(tr("DEBUG_STOOD_AT") % TargetRegistry.label(target_id), true)
	_remeasure_gate()
	refresh()


func _on_face_pressed() -> void:
	if _gate_target_id.is_empty():
		_show_feedback(tr("DEBUG_NO_GATE"), false)
		return
	if not Sensors.dev_face_target(_gate_target_id):
		_show_feedback(tr("DEBUG_DEVICE"), false)
		return
	refresh()


func _on_heading_submitted(text: String) -> void:
	if not text.strip_edges().is_valid_float():
		_show_feedback(tr("DEBUG_HEADING_FAILED") % text, false)
		return
	if not Sensors.dev_set_heading(float(text)):
		_show_feedback(tr("DEBUG_DEVICE"), false)
		return
	refresh()


func _on_add_steps_pressed() -> void:
	if not Sensors.dev_advance_steps(STEPS_PER_PRESS):
		_show_feedback(tr("DEBUG_DEVICE"), false)
		return
	refresh()


func _on_zero_steps_pressed() -> void:
	if not Sensors.dev_set_steps(0):
		_show_feedback(tr("DEBUG_DEVICE"), false)
		return
	refresh()


## The same switch a story's fallback exists for: no reading at all. Turning it off has to reach the
## step's gate, or the tester would keep a gate that is already open and never see the fallback.
func _on_fix_toggled(pressed: bool) -> void:
	if _syncing_fix:
		return
	if not Sensors.dev_set_fix(not pressed):
		_show_feedback(tr("DEBUG_DEVICE"), false)
		refresh()
		return
	_show_feedback(tr("DEBUG_NO_FIX") if pressed else tr("DEBUG_FIX_BACK"), true)
	_remeasure_gate()
	refresh()


func _on_remember_pressed() -> void:
	var saved: Dictionary = Sensors.dev_save_sim_config()
	if bool(saved.get("ok", false)):
		_show_feedback(tr("DEBUG_REMEMBERED") % String(saved.get("path", "")), true)
	else:
		_show_feedback(tr("DEBUG_FAILED") % String(saved.get("reason", "")), false)


func _on_forget_pressed() -> void:
	var cleared: Dictionary = Sensors.dev_clear_sim_config()
	if bool(cleared.get("ok", false)):
		_show_feedback(tr("DEBUG_FORGOTTEN"), true)
	else:
		_show_feedback(tr("DEBUG_FAILED") % String(cleared.get("reason", "")), false)


func _remeasure_gate() -> void:
	if Session.runtime == null or Session.current_step() == null:
		return
	Session.retry_gate()


func _show_feedback(text: String, ok: bool) -> void:
	feedback_label.text = text
	feedback_label.visible = not text.is_empty()
	feedback_label.add_theme_color_override("font_color", UiStyle.GOOD if ok else UiStyle.BAD)


func _rebuild_target_buttons() -> void:
	for child: Node in targets_box.get_children():
		child.queue_free()
	if _target_ids.is_empty():
		targets_box.add_child(UiStyle.muted(tr("DEBUG_NO_TARGETS")))
		return
	for target_id: String in _target_ids:
		var node := UiStyle.quiet_button(tr("DEBUG_STAND_AT") % TargetRegistry.label(target_id))
		node.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		node.pressed.connect(_on_stand_at.bind(target_id))
		targets_box.add_child(node)


# --- Keyboard -----------------------------------------------------------------

## Arrow keys walk the simulated phone while this panel is open, which is what makes a 60 m gate
## testable from a keyboard. A field being typed in keeps its own arrow keys, and nothing here takes
## Escape - the back gesture belongs to App and the screen (ADR-0006).
func _unhandled_key_input(event: InputEvent) -> void:
	if not _expanded or not inputs_available():
		return
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	if get_viewport().gui_get_focus_owner() is LineEdit:
		return

	var metres := _step_metres()
	match key.keycode:
		KEY_UP:
			nudge(metres, 0.0)
		KEY_DOWN:
			nudge(-metres, 0.0)
		KEY_LEFT:
			nudge(0.0, -metres)
		KEY_RIGHT:
			nudge(0.0, metres)
		_:
			return
	accept_event()