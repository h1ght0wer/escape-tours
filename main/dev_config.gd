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


# --- TLS for the relay transport (OI-08) ------------------------------------------------------
#
# The relay speaks plain ws:// on a LAN, which is what it is used for. wss:// is opt-in from
# both ends: the relay needs a certificate and a key, and a client that dials a wss:// address
# decides what to trust. Nothing here is required for a ws:// setup to keep working.
#
#   godot --headless --path . res://net/server/server_boot.tscn -- \
#       --port 9000 --tls-cert cert.pem --tls-key key.pem
#   ESCAPE_TOURS_TLS_CERT=... ESCAPE_TOURS_TLS_KEY=... tools/run_server.sh
#
# Client side: a trusted file holds the CA (or the self-signed cert itself) to verify a wss://
# server against; --tls-insecure is the LAN escape hatch for a self-signed cert when no trusted
# file is at hand - it stops checking the common name, nothing more.

const TLS_CERT_ENV := "ESCAPE_TOURS_TLS_CERT"
const TLS_KEY_ENV := "ESCAPE_TOURS_TLS_KEY"
const TLS_TRUST_ENV := "ESCAPE_TOURS_TLS_TRUST"
const TLS_INSECURE_ENV := "ESCAPE_TOURS_TLS_INSECURE"


## Path to the relay's certificate file, "" when unset. CLI wins over the environment.
static func tls_cert_path() -> String:
	var from_cli := flag("tls-cert")
	return from_cli if not from_cli.is_empty() else OS.get_environment(TLS_CERT_ENV).strip_edges()


## Path to the relay's private key file, "" when unset. CLI wins over the environment.
static func tls_key_path() -> String:
	var from_cli := flag("tls-key")
	return from_cli if not from_cli.is_empty() else OS.get_environment(TLS_KEY_ENV).strip_edges()


## Path to a file of trusted certificates a client verifies a wss:// server against,
## "" when unset - then the system trust store is used.
static func tls_trust_path() -> String:
	var from_cli := flag("tls-trust")
	return from_cli if not from_cli.is_empty() else OS.get_environment(TLS_TRUST_ENV).strip_edges()


## The LAN escape hatch: connect to a wss:// server without verifying its certificate.
static func tls_insecure() -> bool:
	if has_flag("tls-insecure"):
		return true
	var from_env := OS.get_environment(TLS_INSECURE_ENV).strip_edges().to_lower()
	return from_env == "1" or from_env == "true"


## "off", or a one-word summary of what TLS is configured to do, for the status line.
static func tls_summary() -> String:
	if tls_insecure():
		return "insecure (no certificate check)"
	var cert := tls_cert_path()
	var key := tls_key_path()
	if cert.is_empty() and key.is_empty():
		return "off"
	if cert.is_empty() or key.is_empty():
		return "incomplete (needs both a certificate and a key)"
	return "on (cert + key configured)"


# --- Monitoring endpoint (docs/ops/monitoring.md) ------------------------------------------
#
# The relay can serve a read-only HTTP page next to its WebSocket listener: live games and
# client-reported error counts. ESCAPE_TOURS_MONITOR_PORT=0 disables it; a non-empty
# ESCAPE_TOURS_MONITOR_TOKEN puts `Authorization: Bearer <token>` in front of it.

const MONITOR_PORT_ENV := "ESCAPE_TOURS_MONITOR_PORT"
const MONITOR_TOKEN_ENV := "ESCAPE_TOURS_MONITOR_TOKEN"
const DEFAULT_MONITOR_PORT := 9001


## Port for the relay's monitoring endpoint; 0 disables it. CLI wins over the environment.
static func monitor_port() -> int:
	var from_cli := flag("monitor-port")
	if from_cli.is_valid_int():
		return maxi(0, int(from_cli))
	var from_env := OS.get_environment(MONITOR_PORT_ENV).strip_edges()
	if from_env.is_valid_int():
		return maxi(0, int(from_env))
	return DEFAULT_MONITOR_PORT


## Bearer token the monitoring endpoint requires, "" when unset - then it is open on the LAN,
## the same way the relay itself is. CLI wins over the environment.
static func monitor_token() -> String:
	var from_cli := flag("monitor-token")
	if not from_cli.is_empty():
		return from_cli
	return OS.get_environment(MONITOR_TOKEN_ENV).strip_edges()


# --- PC prototype debug inputs -------------------------------------------------
#
# Location gameplay is developed on a laptop, where there is no GPS at all, so the simulated
# provider needs to be seedable from outside: a run that starts at a chosen coordinate is how a
# gate, a fallback and a distance readout get tested by hand.
#
#   godot --path . -- --gps 55.69065,12.57221
#   godot --path . -- --gps 55.69065,12.57221,40 --heading 90 --steps 1200
#   ESCAPE_TOURS_GPS=55.69065,12.57221 godot --path .
#   godot --path . -- --no-gps          # start with no fix, to exercise a step's fallback
#
# They are honoured only while developer tools are on, for the same reason a release build ignores
# a stored relay address: a shipped build cannot be moved onto a clue by whoever runs it.

const GPS_ENV := "ESCAPE_TOURS_GPS"
const HEADING_ENV := "ESCAPE_TOURS_HEADING"
const STEPS_ENV := "ESCAPE_TOURS_STEPS"
const NO_GPS_ENV := "ESCAPE_TOURS_NO_GPS"


static func debug_inputs_enabled() -> bool:
	return is_enabled()


## {"ok", "latitude", "longitude", "accuracy_m", "reason"}. Command line wins over the
## environment; neither is an error when absent - the mock provider then falls back to
## `user://dev_sensors.json` and to standing next to the first target.
static func debug_position() -> Dictionary:
	if not debug_inputs_enabled():
		return {
			"ok": false,
			"reason": "debug sensor inputs are off in a build without developer tools",
		}
	var from_cli := flag("gps")
	var text := from_cli if not from_cli.is_empty() else OS.get_environment(GPS_ENV)
	if text.is_empty():
		return {"ok": false, "reason": "no debug position was given"}
	var parsed := parse_position(text)
	if not bool(parsed["ok"]):
		push_warning("Debug GPS ignored: %s" % String(parsed["reason"]))
	return parsed


## NAN when nothing was given, so the caller can tell "unset" from "zero degrees".
static func debug_heading() -> float:
	if not debug_inputs_enabled():
		return NAN
	var raw := flag("heading")
	if raw.is_empty():
		raw = OS.get_environment(HEADING_ENV)
	if raw.is_empty() or not raw.is_valid_float():
		return NAN
	return GeoMath.wrap_deg(raw.to_float())


## -1 when nothing was given.
static func debug_steps() -> int:
	if not debug_inputs_enabled():
		return -1
	var raw := flag("steps")
	if raw.is_empty():
		raw = OS.get_environment(STEPS_ENV)
	if raw.is_empty() or not raw.is_valid_int():
		return -1
	return maxi(0, int(raw))


static func debug_no_fix() -> bool:
	if not debug_inputs_enabled():
		return false
	if has_flag("no-gps"):
		return true
	var from_env := OS.get_environment(NO_GPS_ENV).strip_edges().to_lower()
	return from_env == "1" or from_env == "true"


## "lat,lon" or "lat,lon,accuracy_m". Deliberately strict: a mistyped coordinate has to say so,
## because silently moving the simulated phone to a plausible-looking place is how a desk test
## passes a clue it never reached.
static func parse_position(text: String) -> Dictionary:
	var parts: PackedStringArray = []
	for part: String in text.split(","):
		parts.append(part.strip_edges())
	if parts.size() < 2 or parts.size() > 3:
		return {"ok": false, "reason": "expected latitude,longitude[,accuracy] (got '%s')" % text}
	if not parts[0].is_valid_float() or not parts[1].is_valid_float():
		return {"ok": false, "reason": "latitude and longitude must be numbers (got '%s')" % text}

	var latitude := float(parts[0])
	var longitude := float(parts[1])
	if absf(latitude) > 90.0 or absf(longitude) > 180.0:
		return {
			"ok": false,
			"reason": "latitude must be -90..90 and longitude -180..180 (got %s, %s)" % [latitude, longitude],
		}

	var accuracy := -1.0
	if parts.size() == 3:
		if not parts[2].is_valid_float():
			return {"ok": false, "reason": "accuracy must be a number of metres (got '%s')" % parts[2]}
		accuracy = maxf(0.0, float(parts[2]))
	return {
		"ok": true,
		"latitude": latitude,
		"longitude": longitude,
		"accuracy_m": accuracy,
		"reason": "",
	}


## Developer tools (teleport, debug screens) stay out of release builds. Override with
## `-- --dev` when you need them inside an exported release build.
static func is_enabled() -> bool:
	if has_flag("dev"):
		return true
	return not OS.has_feature("release")


static func describe() -> String:
	var parts: PackedStringArray = [
		"server=%s" % server_url(),
		"dev tools=%s" % ("on" if is_enabled() else "off"),
		"real sensors only=%s" % ("yes" if force_real_sensors() else "no"),
		"tls=%s" % tls_summary(),
	]
	# A seeded position belongs on the status line: the first thing a location test needs to know
	# is that the phone it is looking at was put somewhere by a command line.
	var position := debug_position()
	if bool(position.get("ok", false)):
		parts.append("debug gps=%.5f, %.5f" % [float(position["latitude"]), float(position["longitude"])])
	return " | ".join(parts)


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