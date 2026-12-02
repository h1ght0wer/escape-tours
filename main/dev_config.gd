class_name DevConfig
extends RefCounted
## Build-time and developer switches, resolved once at startup.
##
## Resolution order for the relay server address:
##   1. command line:      godot --path . -- --server ws://192.168.1.20:9000
##   2. environment:       ESCAPE_TOURS_SERVER=ws://...
##   3. on-device override: only in a dev build, passed in by Settings.relay_url()
##   4. user://dev_config.json  ->  {"server_url": "ws://..."}
##   5. DevConfig.DEFAULT_SERVER_URL
##
## Gameplay code never hardcodes a host; ask Settings.relay_url(), which supplies rule 3.

const DEFAULT_SERVER_URL := "ws://127.0.0.1:9000"
const USER_CONFIG_PATH := "user://dev_config.json"

## Optional cache so command line parsing happens once per run.
static var _cached_user_config: Variant = null


static func server_url(from_device: String = "") -> String:
	var from_cli := flag("server")
	if not from_cli.is_empty():
		return from_cli

	var from_env := OS.get_environment("ESCAPE_TOURS_SERVER")
	if not from_env.is_empty():
		return from_env

	var device := from_device.strip_edges()
	if not device.is_empty():
		return device

	var from_file := _user_config_value("server_url")
	if not from_file.is_empty():
		return from_file

	return DEFAULT_SERVER_URL


## Headless smoke-test helpers: `-- --auto-play harbour_windows`
static func auto_play_story_id() -> String:
	return flag("auto-play")


## Headless smoke-test helpers: `-- --auto-join ABC123`
static func auto_join_code() -> String:
	return flag("auto-join")


static func player_name() -> String:
	var name := flag("name")
	if not name.is_empty():
		return name
	return "Player"


## Opt out of the simulated sensor providers (used by the real-device milestones).
static func force_real_sensors() -> bool:
	return has_flag("real-sensors")


## Developer tools (teleport, debug screens) stay out of release builds. Override with
## `-- --dev` when you need them inside an exported release build.
static func is_enabled() -> bool:
	if has_flag("dev"):
		return true
	return not OS.has_feature("release")


static func describe() -> String:
	return "server=%s | dev tools=%s | real sensors only=%s" % [
		server_url(),
		"on" if is_enabled() else "off",
		"yes" if force_real_sensors() else "no",
	]


static func quiet_logging() -> bool:
	return has_flag("quiet")


## Generic flag reader. Supports `--name value` and `--name=value`.
static func flag(name: String) -> String:
	var args := OS.get_cmdline_user_args()
	var key := "--" + name
	for i in args.size():
		if args[i] == key and i + 1 < args.size():
			return args[i + 1]
		if args[i].begins_with(key + "="):
			return args[i].get_slice("=", 1)
	return ""


static func has_flag(name: String) -> bool:
	return OS.get_cmdline_user_args().has("--" + name)


static func _user_config_value(key: String) -> String:
	if _cached_user_config == null:
		if not FileAccess.file_exists(USER_CONFIG_PATH):
			_cached_user_config = {}
		else:
			var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(USER_CONFIG_PATH))
			_cached_user_config = parsed if parsed is Dictionary else {}
	if _cached_user_config.has(key):
		return String(_cached_user_config[key])
	return ""