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
	# Stand the phone at the first target of the bundled story so gates and puzzles can be
	# tested on a desk or in CI.
	if Sensors.dev_teleport_to("custom_house"):
		set_feedback(tr("MENU_DEV_TELEPORTED"), true)
	else:
		set_feedback(tr("MENU_DEV_TELEPORT_FAILED"), false)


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