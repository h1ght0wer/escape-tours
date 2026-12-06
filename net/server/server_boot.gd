extends Node
## Headless relay entry point, run as its own process:
##
##   godot --headless --path . res://net/server/server_boot.tscn -- --port 9000
##   tools/run_server.sh                # same thing, with the LAN hint printed
##
## TLS (OI-08) is opt-in and fails closed: a certificate without a key, or either file
## being unreadable, stops the relay with the reason instead of silently serving ws://.
##
##   godot --headless --path . res://net/server/server_boot.tscn -- \
##       --port 9000 --tls-cert cert.pem --tls-key key.pem
##
## The relay shares this project's engine code but no UI: net/server only uses
## net/shared plus engine-free helpers, so it can later be lifted into a dedicated server
## export or rewritten as a Node/Go service that speaks the same JSON protocol.
##
## A read-only monitoring endpoint (live games + client-reported errors) can run next to it
## on MONITOR_PORT (default 9001, 0 disables) - see docs/ops/monitoring.md.

const DEFAULT_PORT := 9000

var ws: WsServer = null
var rooms: RoomManager = null
var monitor: MonitorHttpServer = null


func _ready() -> void:
	var port_text := DevConfig.flag("port")
	var port := DEFAULT_PORT if port_text.is_empty() else int(port_text)

	# TLS is opt-in and fails closed (OI-08): a half-configured certificate must not
	# become a plain listener nobody asked for.
	var tls := TlsSetup.server_options(DevConfig.tls_cert_path(), DevConfig.tls_key_path())
	if not bool(tls["ok"]):
		Log.error("Relay TLS configuration refused: %s" % String(tls["reason"]), "ServerBoot")
		push_error(String(tls["reason"]))
		get_tree().quit(1)
		return

	ws = WsServer.new()
	ws.name = "WsServer"
	add_child(ws)

	rooms = RoomManager.new()
	rooms.name = "RoomManager"
	add_child(rooms)
	rooms.ws = ws

	ws.client_connected.connect(rooms.on_peer_connected)
	ws.client_disconnected.connect(rooms.on_peer_disconnected)
	ws.client_data.connect(rooms.handle_client)
	ws.start_failed.connect(_on_start_failed)

	if not ws.start(port, "*", tls["options"] as TLSOptions):
		return

	# The monitoring endpoint is best-effort: if its port is taken the relay keeps serving
	# rooms without it, rather than refusing to start (docs/ops/monitoring.md).
	var monitor_port := DevConfig.monitor_port()
	if monitor_port > 0:
		monitor = MonitorHttpServer.new()
		monitor.name = "MonitorHttpServer"
		add_child(monitor)
		monitor.manager = rooms
		monitor.token = DevConfig.monitor_token()
		if monitor.start(monitor_port):
			print("  http://127.0.0.1:%d/  (monitoring: live games and client errors)" % monitor_port)
			if not monitor.token.is_empty():
				print("  (monitoring requires a bearer token: ESCAPE_TOURS_MONITOR_TOKEN)")

	var scheme := "wss" if ws.using_tls else "ws"
	print("escape-tours relay")
	print("  %s://127.0.0.1:%d  (localhost)" % [scheme, port])
	print("  %s://<this machine's LAN address>:%d  (phones on the same wifi)" % [scheme, port])
	print("  Press Ctrl+C to stop.")
	Log.info("Relay ready on port %d" % port, "ServerBoot")


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		_shutdown("window closed")
	elif what == NOTIFICATION_PREDELETE:
		if ws != null and ws.running:
			_shutdown("predelete")


func _on_start_failed(text: String) -> void:
	Log.error("Relay could not start: %s" % text, "ServerBoot")
	push_error(text)
	get_tree().quit(1)


func _shutdown(reason: String) -> void:
	if ws == null:
		return
	Log.info("Relay shutting down (%s)" % reason, "ServerBoot")
	if monitor != null:
		monitor.stop()
	ws.stop()