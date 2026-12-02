extends ScreenBase
## Hosting: choose a story, name yourself, create the room, then continue to the lobby
## where the join code is shown big enough to read across a table.

## A name longer than this is truncated, not rejected: nobody should have to retype a name
## because they typed too much of it.
const MAX_NAME_LENGTH := 24

var story_field: LineEdit
var name_field: LineEdit
var story_buttons: VBoxContainer
var create_button: Button


func build() -> void:
	name = "CreateGame"
	set_heading(tr("CREATE_GAME_TITLE"))
	set_subheading(tr("CREATE_GAME_SUB"))

	name_field = UiStyle.text_field(tr("CREATE_GAME_YOUR_NAME"))
	name_field.text = Settings.player_name()
	add_control(name_field)

	var stories := Catalog.story_ids()
	if stories.is_empty():
		add_control(UiStyle.body(tr("STORY_BROWSER_EMPTY")))
	else:
		var picker_header := UiStyle.label(tr("CREATE_GAME_PICK"), UiMetrics.FONT_H2)
		add_control(picker_header)
		story_buttons = VBoxContainer.new()
		story_buttons.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		story_buttons.add_theme_constant_override("separation", UiMetrics.GAP_SMALL)
		add_control(story_buttons)
		for story_id: String in stories:
			var entry := Catalog.entry_for(story_id)
			var option := UiStyle.quiet_button("%s  (%s)" % [Catalog.title_for(story_id), story_id])
			option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			option.pressed.connect(_on_story_selected.bind(story_id))
			story_buttons.add_child(option)
			if not bool(entry.get("installed", true)) and not Catalog.is_installed(story_id):
				var warning := UiStyle.muted(tr("CREATE_GAME_NOT_INSTALLED"))
				warning.visible = false
				warning.name = "warning_%s" % story_id
				story_buttons.add_child(warning)

	# A story id can also be typed, which is how a downloaded story is used before the
	# remote catalog lands.
	story_field = UiStyle.text_field(tr("CREATE_GAME_STORY_ID"))
	story_field.text = App.selected_story_id
	add_control(story_field)

	create_button = UiStyle.button(tr("CREATE_GAME_CREATE"), true)
	create_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	create_button.pressed.connect(_on_create_pressed)
	add_control(create_button)

	Session.room_changed.connect(_on_room_changed)
	Session.server_message.connect(_on_server_message)


func _on_story_selected(story_id: String) -> void:
	story_field.text = story_id
	App.select_story(story_id)


func _on_create_pressed() -> void:
	var story_id := story_field.text.strip_edges()
	if story_id.is_empty():
		set_feedback(tr("CREATE_GAME_NEED_STORY"), false)
		return
	var player_name := _clean_name()
	var result := Session.create_game(story_id, player_name)
	if not bool(result["ok"]):
		set_feedback(String(result["reason"]), false)
		return
	Settings.set_player_name(player_name)
	set_status(String(result.get("reason", "")))


func _on_room_changed(snapshot: RoomSnapshot) -> void:
	if snapshot == null:
		return
	App.open_lobby(snapshot.story_id)


func _on_server_message(text: String) -> void:
	set_feedback(text, false)


func _clean_name() -> String:
	var raw := name_field.text.strip_edges()
	if raw.is_empty():
		return DevConfig.player_name()
	return raw.substr(0, MAX_NAME_LENGTH)