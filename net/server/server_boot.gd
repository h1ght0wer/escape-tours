extends Node
## Headless relay entry point, run as its own process:
##
##   godot --headless --path . res://net/server/server_boot.tscn -- --port 9000
##   tools/run_server.sh                # same thing, with the LAN hint printed
##
## The relay shares this project's engine code but no UI: net/server only uses
## net/shared plus engine-free helpers, so it can later be lifted into a dedicated server
## export or rewritten as a Node/Go service that speaks the same JSON protocol.

const DEFAULT_PORT := 9000

var ws: WsServer = null
var rooms: RoomManager = null


func _ready() -> void:
	var port_text := DevConfig.flag("port")
	var port := DEFAULT_PORT if port_text.is_empty() else int(port_text)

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

	if not ws.start(port):
		return

	print("escape-tours relay")
	print("  ws://127.0.0.1:%d  (localhost)" % port)
	print("  ws://<this machine's LAN address>:%d  (phones on the same wifi)" % port)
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
	ws.stop()