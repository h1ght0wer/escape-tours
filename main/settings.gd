extends Node
## Player-facing settings, persisted to user://settings.cfg as JSON (autoload name: `Settings`).
##
## Only user-visible options live here. Build switches (whether to auto-play a story, which
## story to auto-join) live in DevConfig instead. The one exception is the relay address,
## which is honoured only while developer tools are on - a shipped build cannot be pointed
## at a development server by editing a file.

const SAVE_PATH := "user://settings.cfg"
## Settings change one key per keystroke in the settings screen; writing the whole file on
## every one is wasted I/O (code review, June 2026). Writes are coalesced: the first change
## starts a short timer, later changes ride it out, and the file lands once after typing
## stops (or immediately on shutdown via _exit_tree).
const SAVE_DEBOUNCE_SECONDS := 0.5

const PLAYER_NAME_MAX_LENGTH := 24

const DEFAULTS: Dictionary = {
	"locale": "en",
	"player_name": "",
	"hints_enabled": true,
	"motion_effects": true,
	"haptics_enabled": true,
	"music_volume": 0.8,
	"sfx_volume": 1.0,
	# Simulated sensors are the default everywhere; real device providers are opted
	# into per platform by Capabilities once a native provider is registered.
	"use_mock_sensors": true,
	# Relay address override. Honoured only in a dev build (see relay_url below), so a
	# release build can never be pointed at someone's laptop by editing a file.
	"server_url": "",
	# Verbose debug logging: while on, every control press and every local log line is
	# shipped to the relay (net/debug/debug_logger.gd). Off by default - it is a
	# debugging aid, not a player feature, and the flood it generates is deliberate.
	"verbose_debug_logging": false,
}

var values: Dictionary = {}
var loaded_from_file := false
var _save_timer: SceneTreeTimer = null

signal setting_changed(key: String, value: Variant)


func _ready() -> void:
	for key: String in DEFAULTS:
		values[key] = DEFAULTS[key]
	load_settings()
	TranslationServer.set_locale(String(values.get("locale", "en")))


func get_value(key: String, fallback: Variant = null) -> Variant:
	if values.has(key):
		return values[key]
	if DEFAULTS.has(key):
		return DEFAULTS[key]
	return fallback


func set_value(key: String, value: Variant) -> void:
	if values.has(key) and values[key] == value:
		return
	values[key] = value
	if key == "locale":
		TranslationServer.set_locale(String(value))
	setting_changed.emit(key, value)
	_queue_save()


## Coalesces the per-keystroke writes into one file write shortly after typing stops.
func _queue_save() -> void:
	if _save_timer != null and _save_timer.time_left > 0.0:
		return
	_save_timer = get_tree().create_timer(SAVE_DEBOUNCE_SECONDS)
	_save_timer.timeout.connect(save_settings, CONNECT_ONE_SHOT)


func _exit_tree() -> void:
	# A pending debounced write must not die with the node on shutdown.
	if _save_timer != null and _save_timer.time_left > 0.0:
		save_settings()


func reset_to_defaults() -> void:
	values.clear()
	for key: String in DEFAULTS:
		values[key] = DEFAULTS[key]
	TranslationServer.set_locale(String(values.get("locale", "en")))
	save_settings()


## Languages the app can actually show: driven by what l10n/ imported, with English always
## available as the fallback so the settings screen is never empty.
func available_locales() -> PackedStringArray:
	var locales: PackedStringArray = []
	for locale: String in TranslationServer.get_loaded_locales():
		var short := locale.split("-")[0]
		if not short.is_empty() and not locales.has(short):
			locales.append(short)
	if not locales.has("en"):
		locales.insert(0, "en")
	return locales


## The relay this app talks to. A dev build may be pointed at a machine on the LAN from the
## settings screen; a release build ignores that stored value entirely.
func relay_url() -> String:
	if not DevConfig.is_enabled():
		return DevConfig.server_url()
	return DevConfig.server_url(String(values.get("server_url", "")))


## The name other players see in a room. Falls back to the command-line/dev name so a
## headless run still has something to announce.
## Named player_name()/set_player_name() rather than get_name()/set_name(): Node already
## owns name, and GDScript rejects an autoload shadowing it.
func player_name() -> String:
	var stored := String(values.get("player_name", "")).strip_edges()
	if stored.is_empty():
		return DevConfig.player_name()
	return stored


func set_player_name(new_name: String) -> void:
	# One cleaning rule for every path that stores a name (join, create, settings), mirroring
	# what the relay's guard.clean_name() does with it: strip, fold newlines, truncate,
	# re-strip. The screens used to store differently-shaped text for the same setting
	# (code review, June 2026).
	var cleaned := new_name.strip_edges().replace("\n", " ")
	cleaned = cleaned.substr(0, PLAYER_NAME_MAX_LENGTH).strip_edges()
	set_value("player_name", cleaned)


func save_settings() -> void:
	var file := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if file == null:
		Log.error("Could not write settings to %s" % SAVE_PATH, "Settings")
		return
	file.store_string(JSON.stringify(values, "  "))
	loaded_from_file = true


func load_settings() -> void:
	if not FileAccess.file_exists(SAVE_PATH):
		return
	var text := FileAccess.get_file_as_string(SAVE_PATH)
	if text.is_empty():
		return
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		Log.warn("Settings file is not a JSON object; falling back to defaults", "Settings")
		return
	for key: String in parsed:
		if DEFAULTS.has(key):
			values[key] = parsed[key]
	loaded_from_file = true