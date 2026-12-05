class_name WsServer extends Node
## WebSocket listener for the relay process.
##
## Run it headless as its own process:
##   godot --headless --path . res://net/server/server_boot.tscn -- --port 9000
## That keeps the relay runnable with no export template, which is enough for local
## group testing; services/ holds the production hosting notes.

signal listening(port: int)
signal start_failed(error_text: String)
signal client_connected(peer_id: int)
signal client_disconnected(peer_id: int)
signal client_data(peer_id: int, msg: Dictionary)

var peer: WebSocketMultiplayerPeer = null
var port: int = 0
var running := false
## True while the listener is serving wss:// (OI-08). TLS is opt-in: without options
## the relay stays the plain ws:// listener it has always been.
var using_tls := false

var _signals_bound := false


func start(p_port: int, bind_ipv4: String = "*", tls_options: TLSOptions = null) -> bool:
	port = p_port
	peer = WebSocketMultiplayerPeer.new()

	var error := peer.create_server(port, bind_ipv4, tls_options)
	if error != OK:
		var text := "could not listen on port %d (%s)" % [port, error_string(error)]
		Log.error(text, "WsServer")
		peer = null
		start_failed.emit(text)
		return false

	_bind_signals()
	multiplayer.multiplayer_peer = peer
	running = true
	using_tls = tls_options != null
	listening.emit(port)
	var scheme := "wss" if using_tls else "ws"
	Log.info("Relay listening on %s://0.0.0.0:%d" % [scheme, port], "WsServer")
	return true


func stop() -> void:
	if peer != null:
		peer.close()
	if multiplayer.multiplayer_peer != null and multiplayer.multiplayer_peer == peer:
		multiplayer.multiplayer_peer = null
	peer = null
	running = false


func send(peer_id: int, msg: Dictionary) -> Error:
	if not running:
		return ERR_UNCONFIGURED
	return multiplayer.send_bytes(NetMsg.encode(msg), peer_id, MultiplayerPeer.TRANSFER_MODE_RELIABLE, 0)


func broadcast(msg: Dictionary, except_peer_id: int = 0) -> void:
	if not running:
		return
	var bytes := NetMsg.encode(msg)
	for peer_id: int in multiplayer.get_peers():
		if peer_id == except_peer_id:
			continue
		multiplayer.send_bytes(bytes, peer_id, MultiplayerPeer.TRANSFER_MODE_RELIABLE, 0)


func client_count() -> int:
	return multiplayer.get_peers().size() if multiplayer.multiplayer_peer != null else 0


func _bind_signals() -> void:
	if _signals_bound:
		return
	_signals_bound = true
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.peer_packet.connect(_on_data_received)


func _on_peer_connected(peer_id: int) -> void:
	# MultiplayerAPI does not expose the peer's address; logging the id is enough to
	# correlate a lobby row with the relay log.
	Log.info("Client %d connected" % peer_id, "WsServer")
	client_connected.emit(peer_id)


func _on_peer_disconnected(peer_id: int) -> void:
	Log.info("Client %d disconnected" % peer_id, "WsServer")
	client_disconnected.emit(peer_id)


func _on_data_received(peer_id: int, data: PackedByteArray) -> void:
	var msg := NetMsg.decode(data)
	if msg.is_empty():
		Log.warn("Client %d sent a malformed or oversized message (%d bytes)" % [peer_id, data.size()], "WsServer")
		send(peer_id, NetMsg.error_message("malformed message"))
		return
	msg["from"] = peer_id
	client_data.emit(peer_id, msg)