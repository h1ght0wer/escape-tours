extends ScreenBase
## The local play screen: what the story is asking, the puzzle input for it, and the
## buttons a group needs when a clue depends on the real world.
##
## Three states drive everything here:
##   gate satisfied  -> show the puzzle (or the narrative card + Continue)
##   gate not there  -> "Check where we are" (re-measure) and, if the step authored one,
##                      "We are here" (manual confirm fallback)
##   gate unmeasurable -> the fallback text explains what the group should do instead

const MAX_TEAM_FEED := 6

var hud: Hud
var objective_label: Label
var clue_label: Label
var gate_panel: PanelContainer
var gate_label: Label
var check_location_button: Button
var confirm_here_button: Button
var puzzle_host: PuzzleHost
var continue_button: Button
var hint_button: Button
var hint_label: Label
var team_feed_label: Label
## Built only in a dev build: the panel that stands the simulated phone at a clue so location
## gameplay can be played on a PC. A player never sees it, and it is not a screen - opening it must
## not move a group off the step it is on.
var debug_panel: SensorDebugPanel

var _feed_lines: PackedStringArray = []

## The back gesture takes two presses during play: the first explains, the second leaves.
var _back_confirmation := false


func build() -> void:
	name = "PlayScreen"
	set_heading(tr("PLAY_TITLE"))

	hud = Hud.new()
	hud.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_control(hud)

	objective_label = UiStyle.body("")
	objective_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_control(objective_label)

	clue_label = UiStyle.label("", UiMetrics.FONT_H2, UiStyle.ACCENT)
	clue_label.visible = false
	add_control(clue_label)

	_build_gate_panel()

	# Dev builds only: the panel that stands the simulated phone somewhere else, which is how a
	# location gate is played by hand on a laptop. It sits inside the play screen rather than being
	# a screen of its own, so opening it never takes a group off its step.
	if DevConfig.is_enabled():
		debug_panel = SensorDebugPanel.new()
		debug_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		add_control(debug_panel)

	puzzle_host = PuzzleHost.new()
	puzzle_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	puzzle_host.size_flags_vertical = Control.SIZE_EXPAND_FILL
	puzzle_host.answer_submitted.connect(_on_answer)
	add_control(puzzle_host)

	continue_button = UiStyle.button(tr("COMMON_CONTINUE"), true)
	continue_button.visible = false
	continue_button.pressed.connect(_on_continue_pressed)
	add_control(continue_button)

	hint_button = UiStyle.quiet_button(tr("COMMON_HINT"))
	hint_button.pressed.connect(_on_hint_pressed)
	add_control(hint_button)

	hint_label = UiStyle.muted("")
	hint_label.visible = false
	add_control(hint_label)

	team_feed_label = UiStyle.muted("")
	add_control(team_feed_label)

	Session.step_changed.connect(_on_step_changed)
	Session.feedback.connect(_on_feedback)
	Session.team_event.connect(_on_team_event)
	Session.room_changed.connect(_on_room_changed)
	Session.connection_state.connect(_on_connection_state)
	Session.reconnecting.connect(_on_reconnecting)
	Session.story_refused.connect(_on_story_refused)
	Sensors.location_updated.connect(_on_location_updated)

	_refresh_from_session()


## Two presses to leave a story: the first says what is about to happen, the second leaves.
## A stray back gesture should not cost a group its place in the story, and the play screen is
## the only screen that asks before leaving at all - it owns the confirmation and the save on
## exit; App.handle_back() owns where leaving lands.
func on_back_request() -> bool:
	if not _back_confirmation:
		_back_confirmation = true
		set_feedback(tr("GAME_BACK_CONFIRM"), false)
		return true

	_back_confirmation = false
	# Leaving is a pop like any other: the screen that opened the story is the parent this returns
	# to, and App.handle_back() unwinds to it (or to the menu, when there is no parent to pop to).
	# The save on exit is Session.leave_play()'s, so it happens here rather than in enter_menu().
	Session.leave_play()
	return false


func _build_gate_panel() -> void:
	gate_panel = UiStyle.panel()
	gate_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	gate_panel.visible = false
	add_control(gate_panel)

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", UiMetrics.GAP_SMALL)
	gate_panel.add_child(column)

	gate_label = UiStyle.label("", UiMetrics.FONT_BODY, UiStyle.BAD)
	column.add_child(gate_label)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", UiMetrics.GAP)
	column.add_child(row)

	check_location_button = UiStyle.button(tr("COMMON_CHECK_LOCATION"))
	check_location_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	check_location_button.pressed.connect(_on_check_location_pressed)
	row.add_child(check_location_button)

	confirm_here_button = UiStyle.button(tr("COMMON_CONFIRM"))
	confirm_here_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	confirm_here_button.pressed.connect(_on_confirm_here_pressed)
	row.add_child(confirm_here_button)


func _refresh_from_session() -> void:
	if Session.runtime == null:
		var story_id := String(params.get("story_id", App.selected_story_id))
		if not story_id.is_empty():
			var started := Session.start_solo(story_id)
			if not bool(started["ok"]):
				report_load_failure(started)
		if Session.runtime == null:
			return

	hud.apply_team(Session.room_names(), Session.room_code())
	var location := Sensors.location()
	hud.apply_location(_location_text(location), bool(location.get("ok", false)))
	if debug_panel != null:
		debug_panel.set_story(Session.runtime.story)
		debug_panel.apply_step(Session.current_step())
		debug_panel.refresh()

	# The runtime announced this step before the screen existed - auto-play, a room the host
	# started, a resumed save - so paint the step we landed on instead of waiting for the next
	# announcement, which is what left the play screen blank on entry.
	var info: Dictionary = Session.current_step_info()
	if not info.is_empty():
		_on_step_changed(info["step"] as StoryStep, info)


func _on_step_changed(step: StoryStep, info: Dictionary) -> void:
	_back_confirmation = false
	hud.apply_progress(info.get("progress", {}) as Dictionary)
	objective_label.text = Session.text(step.text_id)
	puzzle_host.clear_input()
	hint_label.visible = false
	set_feedback("")
	if debug_panel != null:
		debug_panel.set_story(Session.runtime.story if Session.runtime != null else null)
		debug_panel.apply_step(step)
		debug_panel.refresh()

	var gate: Dictionary = info.get("gate", {})
	var fallback_used := bool(info.get("fallback_applied", false))

	if step.is_puzzle():
		puzzle_host.show_step(step)
	else:
		puzzle_host.clear_step()

	continue_button.visible = not step.is_puzzle() and _gate_open(gate, fallback_used)
	_show_gate_state(gate, step, fallback_used)


func _on_feedback(ok: bool, message: String, _step_id: String) -> void:
	puzzle_host.show_feedback(ok, message)
	set_feedback(message, ok)


func _on_team_event(text: String) -> void:
	_feed_lines.append(text)
	while _feed_lines.size() > MAX_TEAM_FEED:
		_feed_lines.remove_at(0)
	team_feed_label.text = "\n".join(_feed_lines)


func _on_room_changed(snapshot: RoomSnapshot) -> void:
	if snapshot == null:
		hud.apply_team(PackedStringArray(), "")
		return
	hud.apply_team(snapshot.names(), snapshot.code)


func _on_connection_state(connected: bool, reason: String) -> void:
	hud.apply_connection(connected, reason)


## A temporary drop is a line in the HUD, not a reason to leave the story: the room is usually still
## running and this phone is dialling back into it (OI-07).
func _on_reconnecting(attempt: int, total: int, _wait_seconds: float, _reason: String) -> void:
	hud.apply_reconnecting(attempt, total)


## A member that cannot load the story the host started must not sit in a play screen with no step on
## it (ADR-0015). The reason goes to the problem screen, where it can be read and copied (ADR-0014),
## and the room has already been told through story_unavailable.
func _on_story_refused(story_id: String, reason: String) -> void:
	report_load_failure(Session.refusal_record(story_id, reason))


func _on_location_updated(info: Dictionary) -> void:
	hud.apply_location(_location_text(info), bool(info.get("ok", false)))
	if debug_panel != null:
		debug_panel.refresh()
	if Session.runtime == null:
		return
	# Standing at the clue should unlock it without the player pressing anything.
	var step := Session.current_step()
	if step == null:
		return
	var gate: Dictionary = Session.runtime.evaluate_gate(step)
	var previous: Dictionary = Session.runtime.last_gate
	if bool(gate["ok"]) and not bool(previous.get("ok", false)):
		Session.retry_gate()


func _on_answer(answer: Variant) -> void:
	var result := Session.submit_answer(answer)
	# The gate dictionary is the contract, not the reason sentence: story_runtime.gd's
	# submit_answer() attaches the gate it refused on, and pattern-matching human-readable
	# text breaks the moment that text is edited or translated (code review, June 2026).
	if not bool(result["ok"]) and not (result.get("gate", {}) as Dictionary).is_empty():
		_show_gate_state(result.get("gate", {}) as Dictionary, Session.current_step(), false)


func _on_continue_pressed() -> void:
	var moved := Session.advance_narrative()
	if bool(moved.get("ok", false)):
		return
	# A blocked gate still moved the group onto the step it is standing on, and no `step_entered` is
	# coming for it. Painting the step we landed on is what says what the step asks for, rather than
	# leaving the screen on the previous objective with no explanation (guidelines §5).
	var info: Dictionary = Session.current_step_info()
	if not info.is_empty():
		_on_step_changed(info["step"] as StoryStep, info)


func _on_check_location_pressed() -> void:
	var moved := Session.retry_gate()
	if bool(moved["ok"]):
		set_feedback(tr("GAME_GATE_CLEARED"), true)
	else:
		set_feedback(String(moved["reason"]), false)
		_show_gate_state(moved.get("gate", {}) as Dictionary, Session.current_step(), false)


func _on_confirm_here_pressed() -> void:
	var confirmed := Session.confirm_presence()
	if not bool(confirmed["ok"]):
		set_feedback(String(confirmed["reason"]), false)


func _on_hint_pressed() -> void:
	var hint := Session.use_hint(0)
	if not bool(hint["ok"]):
		set_feedback(tr("GAME_NO_HINT_YET"), false)
		return
	hint_label.text = Session.text(String(hint["text_id"]))
	hint_label.visible = true


## Gate panel shows only when the group is blocked, and explains which kind of block it is.
func _show_gate_state(gate: Dictionary, step: StoryStep, fallback_used: bool) -> void:
	var unmet: PackedStringArray = gate.get("unmet", PackedStringArray())
	var unavailable: PackedStringArray = gate.get("unavailable", PackedStringArray())

	if gate.is_empty() or bool(gate.get("ok", false)) or fallback_used:
		gate_panel.visible = false
		confirm_here_button.visible = false
		return

	var lines: PackedStringArray = []
	for entry: String in unmet:
		lines.append(entry)
	for entry: String in unavailable:
		lines.append(entry)

	if not unavailable.is_empty() and step.fallback.has("text_id"):
		lines.append(Session.text(String(step.fallback["text_id"])))

	gate_label.text = "\n".join(lines)
	gate_panel.visible = true
	# Manual confirmation is only offered when the story authored a fallback for this step.
	confirm_here_button.visible = not step.fallback.is_empty() and not unavailable.is_empty()
	check_location_button.visible = not unavailable.is_empty() or not unmet.is_empty()


func _gate_open(gate: Dictionary, fallback_used: bool) -> bool:
	return fallback_used or bool(gate.get("ok", true))


func _location_text(info: Dictionary) -> String:
	if not bool(info.get("ok", false)):
		return "Location: %s" % String(info.get("reason", "unavailable"))
	# Providers report accuracy_m; only some ever fill accuracy_text, so derive the readable
	# form when it is missing rather than showing "(±?)" next to a known accuracy.
	var accuracy_text := String(info.get("accuracy_text", ""))
	if accuracy_text.is_empty():
		var accuracy := float(info.get("accuracy_m", -1.0))
		accuracy_text = "%.0f m" % accuracy if accuracy >= 0.0 else "?"
	return "Location: %s (±%s)" % [
		String(info.get("source", "unknown")),
		accuracy_text,
	]