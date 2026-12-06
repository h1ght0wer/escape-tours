extends ScreenBase
## Joining an existing room. The code field is deliberately the biggest control on the
## screen: it is usually read aloud by the host rather than typed from a screenshot.

var code_field: LineEdit
var name_field: LineEdit
var join_button: Button


func build() -> void:
	name = "JoinGame"
	set_heading(tr("JOIN_GAME_TITLE"))
	set_subheading(tr("JOIN_GAME_SUB"))

	code_field = UiStyle.text_field(tr("JOIN_GAME_CODE_PLACEHOLDER"))
	code_field.custom_minimum_size = Vector2(0, UiMetrics.FIELD_HEIGHT * 1)
	code_field.add_theme_font_size_override("font_size", UiMetrics.FONT_CODE)
	code_field.max_length = UiMetrics.MAX_CODE_LENGTH
	code_field.text_changed.connect(_on_code_changed)
	code_field.text_submitted.connect(func(_text: String) -> void: _on_join_pressed())
	add_control(code_field)

	name_field = UiStyle.text_field(tr("CREATE_GAME_YOUR_NAME"))
	name_field.text = Settings.player_name()
	add_control(name_field)

	join_button = UiStyle.button(tr("JOIN_GAME_JOIN"), true)
	join_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	join_button.pressed.connect(_on_join_pressed)
	add_control(join_button)

	var code := DevConfig.auto_join_code()
	if code.is_empty():
		# A code the app already knows - the room this phone was told to go back to - arrives prefilled,
		# because this screen is where a player types one in at all (ADR-0016, OI-31).
		code = RoomCode.filter_typed(String(params.get("code", "")))
	if not code.is_empty():
		code_field.text = code

	Session.room_changed.connect(_on_room_changed)
	Session.server_message.connect(_on_server_message)
	Session.connection_state.connect(_on_connection_state)


func _on_code_changed(text: String) -> void:
	# Codes are case-insensitive on the relay, so tidy while typing. Per character, not
	# all-or-nothing: a stray character is dropped where it was typed and the rest of the
	# code survives (code review, June 2026: normalize() returns "" for any input with one
	# character outside the alphabet, and assigning that back wiped the field on every
	# keystroke). Joining still validates strictly - RoomCode.is_valid() in _on_join_pressed.
	var filtered := RoomCode.filter_typed(text)
	if filtered != text:
		var removed := text.length() - filtered.length()
		var caret := code_field.caret_column
		code_field.text = filtered
		code_field.caret_column = clampi(caret - removed, 0, filtered.length())


func _on_join_pressed() -> void:
	var code := RoomCode.normalize(code_field.text)
	if not RoomCode.is_valid(code):
		set_feedback(tr("JOIN_GAME_BAD_CODE"), false)
		return
	var player_name := name_field.text.strip_edges()
	if player_name.is_empty():
		player_name = DevConfig.player_name()
	var result := Session.join_game(code, player_name)
	if not bool(result["ok"]):
		set_feedback(String(result["reason"]), false)
		return
	Settings.set_player_name(name_field.text)
	set_status(String(result.get("reason", "")))


func _on_room_changed(snapshot: RoomSnapshot) -> void:
	if snapshot == null:
		return
	App.open_lobby(snapshot.story_id)


func _on_server_message(text: String) -> void:
	set_feedback(text, false)


func _on_connection_state(connected: bool, reason: String) -> void:
	if connected:
		return
	set_feedback(reason, false)