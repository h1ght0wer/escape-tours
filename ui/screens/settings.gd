extends ScreenBase
## User-facing options. Every control here writes straight to Settings, which persists to
## user://settings.cfg and emits setting_changed so the rest of the app reacts at once.

var name_field: LineEdit
var locale_options: OptionButton
var hints_toggle: CheckButton
var motion_toggle: CheckButton
var haptics_toggle: CheckButton
var mock_toggle: CheckButton
var sfx_slider: HSlider
var music_slider: HSlider
var relay_field: LineEdit


func build() -> void:
	name = "Settings"
	set_heading(tr("SETTINGS_TITLE"))

	name_field = UiStyle.text_field(tr("SETTINGS_YOUR_NAME"))
	name_field.text = Settings.player_name()
	name_field.text_changed.connect(_on_name_changed)
	add_control(name_field)

	_add_header(tr("SETTINGS_LANGUAGE"))
	locale_options = OptionButton.new()
	locale_options.custom_minimum_size = Vector2(0, UiMetrics.BUTTON_HEIGHT)
	for index in range(Settings.available_locales().size()):
		var locale_code := Settings.available_locales()[index]
		locale_options.add_item(_locale_label(locale_code), index)
		if locale_code == String(Settings.get_value("locale", "en")):
			locale_options.select(index)
	locale_options.item_selected.connect(_on_locale_selected)
	add_control(locale_options)

	hints_toggle = _add_toggle(tr("SETTINGS_HINTS"), "hints_enabled")
	motion_toggle = _add_toggle(tr("SETTINGS_MOTION"), "motion_effects")
	haptics_toggle = _add_toggle(tr("SETTINGS_HAPTICS"), "haptics_enabled")
	mock_toggle = _add_toggle(tr("SETTINGS_SIMULATED_SENSORS"), "use_mock_sensors")

	_add_header(tr("SETTINGS_VOLUME"))
	sfx_slider = _add_slider("sfx_volume")
	music_slider = _add_slider("music_volume")

	add_spacer()
	var device_header := UiStyle.label(tr("MENU_DEVICE_STATUS"), UiMetrics.FONT_H2)
	add_control(device_header)
	add_control(UiStyle.muted(Capabilities.describe()))
	add_control(UiStyle.muted(Sensors.summary()))
	add_control(UiStyle.muted(DevConfig.describe()))

	var reset_button := UiStyle.quiet_button(tr("SETTINGS_RESET"))
	reset_button.pressed.connect(_on_reset)
	add_control(reset_button)

	if DevConfig.is_enabled():
		# Only a dev build shows this: it lets a phone on the wifi point at a relay running
		# on a laptop, which is how group play is tested before there is a hosted backend.
		_add_header(tr("SETTINGS_DEV"))
		relay_field = UiStyle.text_field(tr("SETTINGS_RELAY"))
		relay_field.text = String(Settings.get_value("server_url", ""))
		relay_field.text_changed.connect(_on_relay_changed)
		add_control(relay_field)
		add_control(UiStyle.muted("%s %s" % [tr("SETTINGS_RELAY_IN_USE"), Settings.relay_url()]))

		var logs_button := UiStyle.quiet_button(tr("SETTINGS_SAVE_LOGS"))
		logs_button.pressed.connect(_on_save_logs)
		add_control(logs_button)


func _add_header(text: String) -> void:
	add_control(UiStyle.label(text, UiMetrics.FONT_H2))


func _add_toggle(text: String, key: String) -> CheckButton:
	var node := CheckButton.new()
	node.text = text
	node.button_pressed = bool(Settings.get_value(key, false))
	node.custom_minimum_size = Vector2(0, UiMetrics.BUTTON_HEIGHT)
	node.add_theme_font_size_override("font_size", UiMetrics.FONT_BUTTON)
	node.toggled.connect(func(pressed: bool) -> void: Settings.set_value(key, pressed))
	add_control(node)
	return node


func _add_slider(key: String) -> HSlider:
	var node := HSlider.new()
	node.min_value = 0.0
	node.max_value = 1.0
	node.step = 0.05
	node.value = float(Settings.get_value(key, 1.0))
	node.custom_minimum_size = Vector2(0, UiMetrics.FIELD_HEIGHT)
	node.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	node.value_changed.connect(func(new_value: float) -> void: Settings.set_value(key, new_value))
	add_control(node)
	return node


func _on_name_changed(text: String) -> void:
	Settings.set_player_name(text)


func _on_locale_selected(index: int) -> void:
	Settings.set_value("locale", Settings.available_locales()[index])
	set_feedback(tr("SETTINGS_LANGUAGE_NOTE"), true)


func _locale_label(locale_code: String) -> String:
	match locale_code:
		"da":
			return "Dansk"
		_:
			return "English"


func _on_reset() -> void:
	Settings.reset_to_defaults()
	set_feedback(tr("SETTINGS_RESET_DONE"), true)


func _on_save_logs() -> void:
	if Log.save_to_file():
		set_feedback("Log written to %s" % Log.LOG_FILE, true)
	else:
		set_feedback(tr("SETTINGS_LOGS_FAILED"), false)


func _on_relay_changed(text: String) -> void:
	Settings.set_value("server_url", text.strip_edges())
	set_feedback(tr("SETTINGS_RELAY_DONE"), true)