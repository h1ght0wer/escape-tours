extends ScreenBase
## First screen after boot: what you can do, plus the device truth the group needs before
## going outside (simulated sensors, missing permission, wrong relay).

var status_labels: Array[Label] = []


func build() -> void:
	name = "MainMenu"
	set_heading(tr("APP_TITLE"))
	set_subheading(tr("MENU_TAGLINE"))

	_add_action(tr("MENU_PLAY_STORIES"), App.browse_stories)
	_add_action(tr("MENU_CREATE_GAME"), App.create_game)
	_add_action(tr("MENU_JOIN_GAME"), App.join_game)
	_add_action(tr("MENU_SETTINGS"), App.open_settings)

	if SaveStore.saved_story_ids().size() > 0:
		_add_quiet(tr("MENU_RESUME"), _resume_last)

	add_spacer()

	var device_header := UiStyle.label(tr("MENU_DEVICE_STATUS"), UiMetrics.FONT_H2)
	add_control(device_header)
	for line in _status_lines():
		var line_label := UiStyle.muted(line)
		status_labels.append(line_label)
		add_control(line_label)

	if DevConfig.is_enabled():
		var dev_header := UiStyle.label(tr("MENU_DEV_TOOLS"), UiMetrics.FONT_H2)
		add_control(dev_header)
		_add_quiet(tr("MENU_DEV_TELEPORT"), _dev_teleport)
		_add_quiet(tr("MENU_DEV_DEBUG"), App.open_debug_report)

	set_status(DevConfig.describe())
	set_back_visible(false)

	Capabilities.capabilities_changed.connect(_refresh_status)


func _status_lines() -> PackedStringArray:
	var lines: PackedStringArray = [
		Capabilities.describe(),
		Sensors.summary(),
		"Relay: %s" % Settings.relay_url(),
	]
	if Capabilities.simulated():
		lines.append(tr("SENSOR_SIMULATED"))
	return lines


func _refresh_status() -> void:
	var lines := _status_lines()
	for index in range(mini(lines.size(), status_labels.size())):
		status_labels[index].text = lines[index]


func _resume_last() -> void:
	var ids := SaveStore.saved_story_ids()
	if ids.is_empty():
		return
	var story_id := ids[ids.size() - 1]
	var result := Session.resume_saved(story_id)
	if bool(result["ok"]):
		App.select_story(story_id)
		App.open_play()
	else:
		report_load_failure(result)


func _dev_teleport() -> void:
	# Stand the phone at the first place the story gates on, so gates and puzzles can be tested on a
	# desk or in CI. The ids come from the story itself - a dev aid must not know a story's places
	# by hand any more than story JSON may hold coordinates.
	var target_id := _first_story_target()
	if target_id.is_empty():
		set_feedback(tr("MENU_DEV_TELEPORT_FAILED"), false)
		return
	if Sensors.dev_teleport_to(target_id):
		set_feedback(tr("MENU_DEV_TELEPORTED"), true)
	else:
		# The device is answering GPS itself, so say which of the two failures happened rather than
		# leave a developer looking for a button that worked.
		set_feedback(tr("MENU_DEV_NO_SIMULATED_GPS"), false)


func _first_story_target() -> String:
	if Session.runtime != null and Session.runtime.story != null:
		var playing: PackedStringArray = Session.runtime.story.target_ids()
		if not playing.is_empty():
			return playing[0]
	if Session.story != null:
		var loaded: PackedStringArray = Session.story.target_ids()
		if not loaded.is_empty():
			return loaded[0]

	var candidates: PackedStringArray = []
	if not App.selected_story_id.is_empty():
		candidates.append(App.selected_story_id)
	for story_id: String in SaveStore.saved_story_ids():
		if not candidates.has(story_id):
			candidates.append(story_id)
	for story_id: String in candidates:
		var result: Dictionary = Session.load_story(story_id)
		if not bool(result.get("ok", false)):
			continue
		var story: Story = result["story"]
		var ids: PackedStringArray = story.target_ids()
		if not ids.is_empty():
			return ids[0]
	return ""


func _add_action(text: String, action: Callable) -> void:
	var node := UiStyle.button(text, true)
	node.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	node.pressed.connect(action)
	add_control(node)


func _add_quiet(text: String, action: Callable) -> void:
	var node := UiStyle.quiet_button(text)
	node.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	node.pressed.connect(action)
	add_control(node)