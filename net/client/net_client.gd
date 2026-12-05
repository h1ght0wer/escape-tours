extends Node
## Transport to the group relay (autoload name: `Net`).
##
## WebSocketMultiplayerPeer carries the connection; every message is a JSON envelope sent
## with multiplayer.send_bytes() (see net/shared/message_types.gd) instead of RPCs, so no
## scene has to exist on both ends of the connection.
##
## One Godot quirk that shapes the protocol: a WebSocketMultiplayerPeer client always
## reports unique id 1, so a client cannot name itself. The relay therefore assigns each
## member an id and echoes it back in `you` inside room_state; that is what Session and
## the lobby screens use as "my id".
##
## A lost connection is not the end of a room. `keep_room_alive` says whether this app still wants to
## be in one, `ReconnectPolicy` says when to dial again and when to stop, and the difference between "I
## left" and "the connection died" is the whole design: only the second is retried (OI-07). The room is
## usually still there - `RoomManager` keeps a room while anyone is in it, and ADR-0015 lets it run
## without its host - so quitting on the first failure quits a game that is still being played.

const PING_INTERVAL := 5.0
## A dial that never completes is a failed dial. `create_client` can sit in CONNECTING when nothing
## answers, and a client that sits there is not retrying - it is waiting politely.
const CONNECT_TIMEOUT_SECONDS := 8.0

signal opened(info: Dictionary)
signal closed(reason: String)
## Emitted instead of `closed` while a loss is being retried: the attempt number, how many the policy
## allows, how long until the next dial, and the reason this one stopped (OI-07).
signal reconnect_scheduled(attempt: int, total: int, wait_seconds: float, reason: String)
signal room_message(msg: Dictionary)

var peer: WebSocketMultiplayerPeer = null
var server_url: String = ""
var connect_error: String = ""
## True while this app wants to be in a room. SessionClient sets it when it asks for one and clears it
## on a deliberate leave - the transport must not second-guess a player who chose to leave (OI-07).
var keep_room_alive := false
var policy: ReconnectPolicy = ReconnectPolicy.new()

var _signals_bound := false
var _ping_accumulator := 0.0
var _reconnect_wait := 0.0
var _dial_elapsed := 0.0
## Guards a teardown that emits `server_disconnected` again, which would otherwise count a second retry
## for a loss that is already being handled.
var _loss_handled := false


func is_connected_to_server() -> bool:
	return peer != null and peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED


func connecting() -> bool:
	return peer != null and peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTING


## Says whether this app still wants a room. A deliberate leave stops the dialling; a socket that died
## on its own must not (OI-07).
func want_room(wanted: bool) -> void:
	keep_room_alive = wanted
	if not wanted:
		_reconnect_wait = 0.0
		policy.reset()


## A dial this app asks for itself: a fresh create or join. It resets the retry budget, so a player who
## presses *Try again* gets the whole policy again rather than the tail end of the last one.
func connect_to_server(url: String = "", keep_alive: bool = false) -> Error:
	keep_room_alive = keep_alive
	policy.reset()
	_reconnect_wait = 0.0
	return _dial(url)


## Whether a retry is waiting to happen. Screens use this to say "reconnecting" instead of "lost".
func is_reconnecting() -> bool:
	return _reconnect_wait > 0.0


func reconnect_wait() -> float:
	return _reconnect_wait


func _dial(url: String = "") -> Error:
	var target := url if not url.is_empty() else Settings.relay_url()
	if is_connected_to_server() or connecting():
		Log.info("Net: already connected to %s" % server_url, "Net")
		return OK

	_teardown_peer()
	_loss_handled = false
	_dial_elapsed = 0.0

	# A wss:// target needs TLS options (OI-08): a trusted file to verify the server
	# against, the system trust store when none was given, or the explicit insecure
	# escape hatch. A trust file that cannot be loaded is a dial failure, not a reason
	# to quietly continue without trust.
	var tls_options: TLSOptions = null
	if target.begins_with("wss://"):
		var tls := TlsSetup.client_options(DevConfig.tls_trust_path(), DevConfig.tls_insecure())
		if not bool(tls["ok"]):
			connect_error = "TLS for %s is refused: %s" % [target, String(tls["reason"])]
			Log.error(connect_error, "Net")
			_handle_loss(connect_error)
			return ERR_INVALID_PARAMETER
		tls_options = tls["options"] as TLSOptions

	peer = WebSocketMultiplayerPeer.new()
	var error := peer.create_client(target, tls_options)
	if error != OK:
		connect_error = "could not open a connection to %s (%s)" % [target, error_string(error)]
		Log.error(connect_error, "Net")
		peer = null
		# A dial that could not even start is a loss like any other. If a room is still wanted, it is
		# retried on the same schedule instead of ending the game here (OI-07).
		_handle_loss(connect_error)
		return error

	server_url = target
	connect_error = ""
	_bind_multiplayer_signals()
	multiplayer.multiplayer_peer = peer
	Log.info("Net: dialling relay %s" % target, "Net")
	return OK


func _retry_dial() -> void:
	_reconnect_wait = 0.0
	_dial(server_url)


func disconnect_from_server(reason: String = "closed by client") -> void:
	want_room(false)
	if peer == null:
		return
	_teardown_peer()
	closed.emit(reason)


## Drops the socket as if the network did it: the peer closes without clearing `keep_room_alive`, so the
## policy treats it as a loss and dials again. `tools/net_probe.gd` uses this to prove a recovery over a
## real WebSocket, because a test harness cannot walk a phone out of range (OI-07).
func drop_connection(reason: String = "relay connection lost") -> void:
	_handle_loss(reason)


func send(type: String, payload: Dictionary = {}) -> Error:
	if not is_connected_to_server():
		return ERR_UNCONFIGURED
	var msg := NetMsg.make(type, payload)
	var bytes := NetMsg.encode(msg)
	return multiplayer.send_bytes(bytes, 1, MultiplayerPeer.TRANSFER_MODE_RELIABLE, 0)


func my_transport_id() -> int:
	return multiplayer.get_unique_id() if multiplayer.multiplayer_peer != null else 0


func _process(delta: float) -> void:
	if is_reconnecting():
		_reconnect_wait -= delta
		if _reconnect_wait > 0.0:
			return
		_retry_dial()
		return

	if connecting():
		_dial_elapsed += delta
		if _dial_elapsed >= CONNECT_TIMEOUT_SECONDS:
			_handle_loss("relay %s did not answer within %ds" % [server_url, CONNECT_TIMEOUT_SECONDS])
		return

	if not is_connected_to_server():
		return
	_ping_accumulator += delta
	if _ping_accumulator < PING_INTERVAL:
		return
	_ping_accumulator = 0.0
	send(NetMsg.TYPE_PING, {})


## One lost connection, handled once. `ReconnectPolicy.decide` says whether this is worth dialling
## again - the normal case for a group game - or whether the transport stops and `closed` carries why
## (OI-07).
func _handle_loss(reason: String) -> void:
	if _loss_handled:
		return
	_loss_handled = true
	_dial_elapsed = 0.0
	_reconnect_wait = 0.0
	_teardown_peer()

	var outcome: Dictionary = policy.decide(keep_room_alive, reason)
	if bool(outcome["retry"]):
		# Set before the signal so a listener that asks `is_reconnecting()` sees the truth it is told.
		_reconnect_wait = float(outcome["wait"])
		Log.warn("Net: %s" % String(outcome["text"]), "Net")
		reconnect_scheduled.emit(int(outcome["attempt"]), int(outcome["total"]), _reconnect_wait, reason)
		return

	connect_error = String(outcome["text"])
	if keep_room_alive:
		Log.error("Net: %s" % connect_error, "Net")
	else:
		Log.warn("Net: %s" % reason, "Net")
	closed.emit(connect_error)


func _bind_multiplayer_signals() -> void:
	if _signals_bound:
		return
	_signals_bound = true
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.server_disconnected.connect(_on_server_disconnected)
	multiplayer.peer_packet.connect(_on_data_received)


func _teardown_peer() -> void:
	if peer != null:
		# A peer that already finished closing itself answers `close()` with a Godot error, which would
		# put a scary ERROR line in the log for a loss that was handled correctly (OI-07).
		if peer.get_connection_status() != MultiplayerPeer.CONNECTION_DISCONNECTED:
			peer.close()
	if multiplayer.multiplayer_peer != null and multiplayer.multiplayer_peer == peer:
		multiplayer.multiplayer_peer = null
	peer = null


func _on_connected_to_server() -> void:
	# A dial that came back after retries is a different event from a first dial: the budget is fresh
	# again, and `SessionClient` has to know it is re-joining a room rather than opening one.
	var retried := policy.retries_used > 0
	_reconnect_wait = 0.0
	_dial_elapsed = 0.0
	_loss_handled = false
	if retried:
		Log.info("Net: connected to relay %s after %s" % [server_url, policy.describe()], "Net")
	else:
		Log.info("Net: connected to relay %s" % server_url, "Net")
	policy.reset()
	opened.emit({
		"url": server_url,
		"transport_id": my_transport_id(),
		"retried": retried,
	})


func _on_connection_failed() -> void:
	_handle_loss("relay %s refused the connection" % server_url)


func _on_server_disconnected() -> void:
	_handle_loss("relay connection lost")


func _on_data_received(sender_id: int, data: PackedByteArray) -> void:
	var msg := NetMsg.decode(data)
	if msg.is_empty():
		Log.warn("Net: dropped malformed message from peer %d (%d bytes)" % [sender_id, data.size()], "Net")
		return

	var type := NetMsg.type_of(msg)
	if type == NetMsg.TYPE_PONG:
		return

	msg["from"] = sender_id
	room_message.emit(msg)