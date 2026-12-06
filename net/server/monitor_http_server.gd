class_name MonitorHttpServer
extends Node
## A tiny read-only HTTP monitoring endpoint for the relay process (docs/ops/monitoring.md).
##
##   GET /              - a self-refreshing page: live rooms and client-reported error counts
##   GET /games.json    - the same facts as JSON, for scripts and uptime checks
##   GET /errors.json   - relay-wide client-error counts, grouped by context/stage
##   GET /debug.json    - verbose debug events from clients (net/debug/debug_logger.gd),
##                        the bounded ring buffer RoomManager keeps while the setting is on
##
## Deliberately not a web framework: one TCPServer polled on the main thread, HTTP/1.0 with
## Connection: close, no keep-alive, no caching, no request bodies. Read-only by design - the
## endpoint shows what RoomManager already knows and cannot change the relay's state. When
## `token` is set, every request must carry `Authorization: Bearer <token>` or it gets a 401.


## Requests larger than this are refused: a monitoring endpoint has no use for a big body.
const MAX_REQUEST_BYTES := 16384

var manager: RoomManager = null
var token: String = ""
var running := false
var port := 0

var _server: TCPServer = null
var _connections: Array[StreamPeerTCP] = []
var _buffers: Array[PackedByteArray] = []
## Frames left to let a written response drain before the connection is dropped. A response is
## written in one put_data; closing the socket immediately can discard the send buffer.
var _drain: Array[int] = []


func start(p_port: int) -> bool:
	port = p_port
	_server = TCPServer.new()
	var err := _server.listen(port, "*")
	if err != OK:
		Log.error("Monitoring endpoint could not listen on port %d: %s" % [port, error_string(err)], "MonitorHttpServer")
		return false
	running = true
	Log.info("Monitoring endpoint listening on port %d" % port, "MonitorHttpServer")
	return true


func stop() -> void:
	running = false
	for conn: StreamPeerTCP in _connections:
		conn.disconnect_from_host()
	_connections.clear()
	_buffers.clear()
	_drain.clear()
	if _server != null:
		_server.stop()


func _process(_delta: float) -> void:
	if not running or _server == null:
		return
	while _server.is_connection_available():
		var conn := _server.take_connection()
		if conn != null:
			_accept(conn)
	for i in range(_connections.size() - 1, -1, -1):
		_pump(i)


func _pump(i: int) -> void:
	var conn := _connections[i]
	# A response has been written; give the send buffer a few frames to drain, then drop.
	if _drain[i] > 0:
		_drain[i] += 1
		if _drain[i] > 3:
			_drop(i)
		return
	var status := conn.get_status()
	if status != StreamPeerTCP.STATUS_CONNECTED:
		_drop(i)
		return
	var available := conn.get_available_bytes()
	if available > 0:
		var read := conn.get_data(mini(available, MAX_REQUEST_BYTES + 1 - _buffers[i].size()))
		if int(read[0]) != OK:
			_drop(i)
			return
		_buffers[i].append_array(read[1])
	if _buffers[i].size() > MAX_REQUEST_BYTES:
		_respond_and_close(i, _http(431, "Request Header Fields Too Large", "{}", "application/json"))
		return
	var text := _buffers[i].get_string_from_ascii()
	if text.find("\r\n\r\n") < 0:
		return  # headers not complete yet; wait for more bytes
	_respond_and_close(i, _handle_request(text))


func _drop(i: int) -> void:
	if i < 0 or i >= _connections.size():
		return
	_connections[i].disconnect_from_host()
	_connections.remove_at(i)
	_buffers.remove_at(i)
	_drain.remove_at(i)


func _respond_and_close(i: int, response: PackedByteArray) -> void:
	_connections[i].put_data(response)
	_drain[i] = 1


func _handle_request(text: String) -> PackedByteArray:
	var lines := text.split("\r\n")
	var request_line := String(lines[0]) if not lines.is_empty() else ""
	var parts := request_line.split(" ")
	var path := "/"
	if parts.size() >= 2:
		path = parts[1]
	if not token.is_empty() and not _is_authorized(lines):
		return _http(401, "Unauthorized", JSON.stringify({"error": "unauthorized"}), "application/json")
	var route := path
	var query_at := route.find("?")
	if query_at >= 0:
		route = route.left(query_at)
	match route:
		"/":
			return _http(200, "OK", _dashboard_html(), "text/html; charset=utf-8")
		"/games.json":
			return _http(200, "OK", JSON.stringify(_monitor_payload()["rooms"]), "application/json")
		"/errors.json":
			return _http(200, "OK", JSON.stringify(_monitor_payload()["client_errors"]), "application/json")
		"/debug.json":
			return _http(200, "OK", JSON.stringify(_monitor_payload()["debug"]), "application/json")
		"/health":
			return _http(200, "OK", JSON.stringify({"status": "ok"}), "application/json")
		_:
			return _http(404, "Not Found", JSON.stringify({"error": "not found"}), "application/json")


func _is_authorized(lines: Array) -> bool:
	for line: Variant in lines.slice(1):
		var text := String(line)
		if text.to_lower().begins_with("authorization:"):
			var value := text.substr(text.find(":") + 1).strip_edges()
			return value == "Bearer " + token
	return false


func _monitor_payload() -> Dictionary:
	if manager == null:
		return {
			"rooms": [], "room_count": 0,
			"client_errors": {"total": 0, "by_context_stage": {}, "recent": []},
			"debug": {"click_total": 0, "log_total": 0, "recent": []},
		}
	return manager.monitor_payload()


func _accept(conn: StreamPeerTCP) -> void:
	_connections.append(conn)
	_buffers.append(PackedByteArray())
	_drain.append(0)


## The self-refreshing page. Plain table markup on purpose: it has to stay readable when someone
## is debugging a live game from a phone, and it must not depend on anything but the browser.
func _dashboard_html() -> String:
	var payload := _monitor_payload()
	var rooms: Array = payload["rooms"]
	var errors: Dictionary = payload["client_errors"]
	var room_rows := PackedStringArray()
	for room: Variant in rooms:
		var r: Dictionary = room
		var last_err: Dictionary = r.get("last_client_error", {})
		var err_cell := "0"
		if int(r.get("client_errors", 0)) > 0:
			err_cell = "%d &mdash; %s" % [
				int(r.get("client_errors", 0)),
				_esc("%s [%s] %s" % [
					String(last_err.get("context", "")),
					String(last_err.get("stage", "")),
					String(last_err.get("message", "")),
				]),
			]
		room_rows.append("<tr><td>%s</td><td>%d</td><td>%s</td><td>%d</td><td>%d</td><td>%s</td></tr>" % [
			_esc(String(r.get("code", ""))),
			int(r.get("members", 0)),
			"yes" if bool(r.get("started", false)) else "no",
			int(r.get("host", 0)),
			int(r.get("idle_seconds", 0)),
			err_cell,
		])
	if room_rows.is_empty():
		room_rows.append("<tr><td colspan=\"6\">no live games</td></tr>")
	var error_rows := PackedStringArray()
	var counts: Dictionary = errors.get("by_context_stage", {})
	var count_keys := counts.keys()
	count_keys.sort()
	for key: Variant in count_keys:
		error_rows.append("<tr><td>%s</td><td>%d</td></tr>" % [_esc(String(key)), int(counts[key])])
	if error_rows.is_empty():
		error_rows.append("<tr><td colspan=\"2\">none</td></tr>")
	var recent_rows := PackedStringArray()
	var recent: Array = errors.get("recent", [])
	for i in range(recent.size() - 1, maxi(recent.size() - 10, -1), -1):
		var entry: Dictionary = recent[i]
		recent_rows.append("<tr><td>%s</td><td>%s</td><td>%s</td></tr>" % [
			_esc(String(entry.get("key", ""))),
			_esc(String(entry.get("message", ""))),
			_esc(String(entry.get("version", ""))),
		])
	if recent_rows.is_empty():
		recent_rows.append("<tr><td colspan=\"3\">none</td></tr>")
	return """<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta http-equiv="refresh" content="5">
<title>escape-tours relay</title>
<style>
body{font-family:system-ui,sans-serif;margin:2rem;background:#14161a;color:#e8e6e1}
h1{font-size:1.2rem;margin:0 0 .2rem}
p.meta{color:#9aa0a6;margin:0 0 1rem}
h2{font-size:1rem;margin:1.2rem 0 .4rem;color:#c9d1d9}
table{border-collapse:collapse}
td,th{border:1px solid #33363c;padding:.3rem .6rem;text-align:left;font-size:.9rem}
th{background:#1d2025}
</style>
</head>
<body>
<h1>escape-tours relay</h1>
<p class="meta">%d live game(s) &middot; %d client-reported error(s) &middot; refreshes every 5 s</p>
<h2>Live games</h2>
<table>
<tr><th>code</th><th>members</th><th>started</th><th>host peer</th><th>idle (s)</th><th>client errors</th></tr>
%s
</table>
<h2>Client errors by context/stage</h2>
<table>
<tr><th>context/stage</th><th>count</th></tr>
%s
</table>
<h2>Recent client errors (newest last, up to 10)</h2>
<table>
<tr><th>context/stage</th><th>message</th><th>app version</th></tr>
%s
</table>
</body>
</html>
""" % [rooms.size(), int(errors.get("total", 0)), "\n".join(room_rows), "\n".join(error_rows), "\n".join(recent_rows)]


## A complete HTTP/1.0 response. The body length is measured in bytes, not characters, so a
## multi-byte error message cannot desynchronise Content-Length.
func _http(status: int, reason: String, body: String, content_type: String) -> PackedByteArray:
	var headers := PackedStringArray([
		"HTTP/1.0 %d %s" % [status, reason],
		"Content-Type: %s" % content_type,
		"Content-Length: %d" % body.to_utf8_buffer().size(),
		"Cache-Control: no-store",
		"Connection: close",
	])
	var out := ("\r\n".join(headers) + "\r\n\r\n").to_utf8_buffer()
	out.append_array(body.to_utf8_buffer())
	return out


## Escapes text that came from a client (an error message, a context string) before it reaches
## the dashboard's HTML, so a phone cannot inject markup into the monitoring page.
func _esc(text: String) -> String:
	return text.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace("\"", "&quot;")