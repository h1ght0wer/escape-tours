extends Node
## TLS transport checks for the relay (OI-08). The only check suite that opens real sockets.
##
## Run with: tools/run_checks.sh  (or: godot --headless --path . res://tests/tls_checks.tscn)
##
## What is proven here, with the production WsServer and the production Net transport:
##   1. TlsSetup's builders refuse a half-configured TLS setup and accept the fixture cert/key.
##   2. The relay process serves wss:// and a client that trusts the server's certificate
##      connects and can carry a whole room handshake - including a join refusal reaching the
##      player as an error message.
##   3. A wss:// client that trusts nothing is refused against a self-signed certificate:
##      verification fails closed, it does not silently continue.
##   4. The insecure escape hatch (ESCAPE_TOURS_TLS_INSECURE / --tls-insecure) connects to the
##      same self-signed server, which is what the LAN workflow needs.
##   5. A half-configured relay (cert without key) refuses to serve at all: fail closed.
##
## The relay runs as its own child process on purpose. A SceneTree's MultiplayerAPI holds exactly
## one multiplayer peer at a time: an in-process server and client fight over it, the client peer
## replaces the server peer and the listener stops being polled - which looks like a TLS handshake
## failure but is not one. Production runs the relay in its own process (tools/run_server.sh,
## tools/net_smoke.sh); this check does the same.
##
## Readiness is proven by dialling, not by a TCP probe: in this headless engine build
## StreamPeerTCP's status never leaves STATUS_CONNECTING - even against a listener that has
## already accepted the connection - so a port probe would report "not listening" forever
## (ADR-0019). The production client path (Net -> WebSocketMultiplayerPeer ->
## connected_to_server / connection_failed) reports failures honestly, so the checks wait on it.
##
## The fixture certificate and key live in tests/fixtures/tls/ and are committed, so the checks
## are reproducible anywhere. The environment variables a check sets are process-local and are
## reset after each phase; run_checks.sh additionally gives the whole run an isolated profile.

const CheckReport := preload("res://tests/check_report.gd")

const FIXTURE_CERT := "res://tests/fixtures/tls/server_cert.pem"
const FIXTURE_KEY := "res://tests/fixtures/tls/server_key.pem"
const DEFAULT_CHECK_PORT := 9573
## Generous on purpose: a refusal that never arrives is the bug being checked for, and the
## wait has to cover Net's own dial timeout (CONNECT_TIMEOUT_SECONDS) plus the handshake.
const PHASE_TIMEOUT_MS := 20000
## How long to wait for the relay child process to start listening. Godot's boot is the slow
## part; on a loaded machine it can take a couple of seconds.
const RELAY_START_TIMEOUT_MS := 20000
## The fail-closed phase proves a negative - nothing ever listens - so it needs far less patience.
const FAIL_CLOSED_TIMEOUT_MS := 8000
## Pause between readiness-probe dials while the relay child boots: a refused dial is cheap,
## but hammering a booting process at frame rate is not.
const RETRY_INTERVAL_S := 0.25

var checks := CheckReport.new("tls")
var port := DEFAULT_CHECK_PORT
var relay_pid := -1

var _opened := false
var _closed_reason := ""
var _messages: Array[Dictionary] = []


func _ready() -> void:
	var port_text := OS.get_environment("TLS_CHECK_PORT").strip_edges()
	if not port_text.is_empty():
		port = int(port_text)

	Net.opened.connect(_on_net_opened)
	Net.closed.connect(_on_net_closed)
	Net.room_message.connect(_on_room_message)

	_check_builders()
	await _check_fail_closed_relay()
	await _check_live_transport()

	if checks.report() == 0:
		get_tree().quit(0)
		return
	Log.save_to_file()
	get_tree().quit(1)


## The builders, without a socket in sight.
func _check_builders() -> void:
	var cert := ProjectSettings.globalize_path(FIXTURE_CERT)
	var key := ProjectSettings.globalize_path(FIXTURE_KEY)

	var none := TlsSetup.server_options("", "")
	checks.check("server_options: no cert and no key is the plain ws:// default",
			bool(none["ok"]) and none["options"] == null, String(none["reason"]))

	var cert_only := TlsSetup.server_options(cert, "")
	checks.check("server_options: cert without key is refused",
			not bool(cert_only["ok"]) and not String(cert_only["reason"]).is_empty(), "")

	var key_only := TlsSetup.server_options("", key)
	checks.check("server_options: key without cert is refused",
			not bool(key_only["ok"]) and not String(key_only["reason"]).is_empty(), "")

	var missing := TlsSetup.server_options("/nonexistent/cert.pem", "/nonexistent/key.pem")
	checks.check("server_options: unreadable cert is refused with a reason",
			not bool(missing["ok"]) and not String(missing["reason"]).is_empty(), "")

	var good := TlsSetup.server_options(cert, key)
	checks.check("server_options: fixture cert and key produce TLS options",
			bool(good["ok"]) and good["options"] != null, String(good["reason"]))

	var no_trust := TlsSetup.client_options("", false)
	checks.check("client_options: no trust file falls back to the system store",
			bool(no_trust["ok"]) and no_trust["options"] != null, String(no_trust["reason"]))

	var with_trust := TlsSetup.client_options(cert, false)
	checks.check("client_options: a trust file loads",
			bool(with_trust["ok"]) and with_trust["options"] != null, String(with_trust["reason"]))

	var bad_trust := TlsSetup.client_options("/nonexistent/trust.pem", false)
	checks.check("client_options: unreadable trust file is refused with a reason",
			not bool(bad_trust["ok"]) and not String(bad_trust["reason"]).is_empty(), "")

	var unsafe := TlsSetup.client_options("", true)
	checks.check("client_options: the insecure escape hatch builds",
			bool(unsafe["ok"]) and unsafe["options"] != null, String(unsafe["reason"]))


## A half-configured TLS setup must stop the relay, not quietly serve ws:// (OI-08's fail-closed
## claim). Spawn the real relay entry point with a cert but no key and prove nothing listens.
func _check_fail_closed_relay() -> void:
	var cert := ProjectSettings.globalize_path(FIXTURE_CERT)
	var pid := _start_relay_process(cert, "")
	if not checks.check("fail-closed: the half-configured relay child could not even spawn", pid > 0,
			"OS.create_process failed"):
		return
	# A half-configured TLS setup must serve nothing at all: not wss:// and no silent fall
	# back to a plain ws:// listener nobody asked for. Dial it as a real client on both
	# schemes and require that nothing ever opens.
	var wss_opened := await _dial_until_open(FAIL_CLOSED_TIMEOUT_MS, "wss://127.0.0.1:%d" % port)
	var ws_opened := await _dial_until_open(FAIL_CLOSED_TIMEOUT_MS, "ws://127.0.0.1:%d" % port)
	OS.kill(pid)  # the child quits itself on refusal; this is belt and braces
	var served_over := "wss" if wss_opened == "opened" else ("ws" if ws_opened == "opened" else "")
	checks.check("fail-closed: a cert without a key stops the relay instead of serving",
			served_over.is_empty(),
			"a client got in over %s://" % served_over if not served_over.is_empty() else "")


## The same builders' answers, put through the real transport: the relay in its own child
## process, this process as the client, over a real socket.
func _check_live_transport() -> void:
	var cert := ProjectSettings.globalize_path(FIXTURE_CERT)
	var key := ProjectSettings.globalize_path(FIXTURE_KEY)
	var url := "wss://127.0.0.1:%d" % port

	relay_pid = _start_relay_process(cert, key)
	if not checks.check("live: the relay process spawns", relay_pid > 0, "OS.create_process failed"):
		return

	# The trust file is set before the readiness probe on purpose: the probe dials as a real
	# client, and a client that trusts nothing cannot tell "the relay is not up yet" from
	# "the relay refused me". A client that trusts the cert opening *is* the proof the relay
	# listens - there is no separate port probe, because in this headless build a TCP probe
	# cannot see an open port at all (StreamPeerTCP's status never leaves CONNECTING).
	OS.set_environment(DevConfig.TLS_TRUST_ENV, cert)
	var outcome := await _dial_until_open(RELAY_START_TIMEOUT_MS, url)
	checks.check("live: a client that trusts the cert connects over wss://",
			outcome == "opened", _detail(outcome))

	if outcome == "opened":
		Net.send(NetMsg.TYPE_CREATE, {
				"story_id": "harbour_windows",
				"name": "tls-check",
				NetMsg.FIELD_GROUP_PROTOCOL: NetMsg.GROUP_PROTOCOL,
				NetMsg.FIELD_APP_VERSION: AppVersion.current(),
		})
		var room_state := await _wait_for_message(NetMsg.TYPE_ROOM_STATE)
		checks.check("live: the room handshake works over TLS", not room_state.is_empty(),
				"no room_state arrived within %d ms" % PHASE_TIMEOUT_MS)

		# A join refusal must reach the player as an error message over the TLS transport -
		# this is the second half of OI-08: refusals surface, they do not vanish at the relay.
		_messages.clear()
		Net.send(NetMsg.TYPE_JOIN, {
			"code": "ZZZZZZ",
			"name": "tls-check",
			NetMsg.FIELD_GROUP_PROTOCOL: NetMsg.GROUP_PROTOCOL,
			NetMsg.FIELD_APP_VERSION: AppVersion.current(),
		})
		var refusal := await _wait_for_message(NetMsg.TYPE_ERROR)
		var refusal_text := String(NetMsg.payload_of(refusal).get("message", ""))
		checks.check("live: a join refusal surfaces to the player over TLS",
				not refusal_text.is_empty(),
				refusal_text if not refusal_text.is_empty() else "no error message arrived")

	Net.disconnect_from_server("tls check phase 1 done")

	# A client that trusts nothing is refused against a self-signed certificate: verification
	# fails closed. This is the check that would catch a silent fall back to no verification.
	OS.set_environment(DevConfig.TLS_TRUST_ENV, "")
	_reset_connection_state()
	Net.connect_to_server(url, false)
	outcome = await _wait_until()
	checks.check("live: a client that trusts nothing refuses the self-signed cert",
			outcome == "refused" and not _closed_reason.is_empty() and not _opened,
			_detail(outcome))

	Net.disconnect_from_server("tls check phase 2 done")

	# The insecure escape hatch connects to the same server: the LAN workflow for a
	# self-signed certificate, and proof the refusal above was about trust, not TLS itself.
	OS.set_environment(DevConfig.TLS_INSECURE_ENV, "1")
	_reset_connection_state()
	Net.connect_to_server(url, false)
	outcome = await _wait_until()
	checks.check("live: the insecure escape hatch connects to the self-signed cert",
			outcome == "opened", _detail(outcome))
	OS.set_environment(DevConfig.TLS_INSECURE_ENV, "")

	Net.disconnect_from_server("tls checks done")


func _reset_connection_state() -> void:
	_opened = false
	_closed_reason = ""
	_messages.clear()


## Waits until the client connection reaches a terminal state and reports which one: "opened",
## "refused" or "silent". Callers compare the outcome against what the phase expects - a plain
## bool would let a refusal pass a check that wanted a connection.
func _wait_until(timeout_ms: int = PHASE_TIMEOUT_MS) -> String:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		if _opened:
			return "opened"
		if not _closed_reason.is_empty():
			return "refused"
		await get_tree().process_frame
	return "silent"


## Waits for a message of `type` to arrive from the relay; returns its payload, empty if none did.
func _wait_for_message(type: String, timeout_ms: int = PHASE_TIMEOUT_MS) -> Dictionary:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		var msg := _last_message_of(type)
		if not msg.is_empty():
			return msg
		await get_tree().process_frame
	return {}


## What to report when a phase did not reach the outcome it expected.
func _detail(outcome: String) -> String:
	if not _closed_reason.is_empty():
		return _closed_reason
	if outcome == "silent":
		return "nothing happened: no opened and no closed signal within the timeout"
	return Net.connect_error


func _last_message_of(type: String) -> Dictionary:
	for i: int in range(_messages.size() - 1, -1, -1):
		if NetMsg.type_of(_messages[i]) == type:
			return _messages[i]
	return {}


func _on_net_opened(_info: Dictionary) -> void:
	_opened = true


func _on_net_closed(reason: String) -> void:
	_closed_reason = reason


func _on_room_message(msg: Dictionary) -> void:
	_messages.append(msg)


## Dials the relay as a real client until the connection opens or the deadline passes, and
## reports the outcome: "opened", "refused" or "silent". This - not a TCP probe - is how the
## checks detect a listening relay: StreamPeerTCP's status never leaves STATUS_CONNECTING in
## this headless build, even against a listener that has accepted the connection, while the
## production client path reports failures honestly (ADR-0019).
func _dial_until_open(timeout_ms: int, url: String) -> String:
	var deadline := Time.get_ticks_msec() + timeout_ms
	var last := "silent"
	while Time.get_ticks_msec() < deadline:
		_reset_connection_state()
		Net.connect_to_server(url, false)
		last = await _wait_until(mini(PHASE_TIMEOUT_MS, deadline - Time.get_ticks_msec()))
		if last == "opened":
			return "opened"
		await get_tree().create_timer(RETRY_INTERVAL_S).timeout
	return last


func _start_relay_process(cert: String = "", key: String = "") -> int:
	var args := PackedStringArray([
			"--headless", "--path", _project_dir(), "res://net/server/server_boot.tscn",
			"--", "--port", str(port),
	])
	if not cert.is_empty():
		args.append("--tls-cert")
		args.append(cert)
	if not key.is_empty():
		args.append("--tls-key")
		args.append(key)
	# create_process takes no pipe flags on this engine build: the child inherits this
	# process's stdout/stderr, so the relay's own "Relay listening on wss://..." line and
	# any refusal reason land in the same log as the checks - evidence, not noise.
	return OS.create_process(OS.get_executable_path(), args, false)


func _stop_relay() -> void:
	if relay_pid > 0:
		OS.kill(relay_pid)
		relay_pid = -1


func _project_dir() -> String:
	return ProjectSettings.globalize_path("res://").trim_suffix("/")


func _exit_tree() -> void:
	_stop_relay()
