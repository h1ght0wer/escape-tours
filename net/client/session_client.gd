class_name SessionClient
extends RefCounted
## Room-facing wrapper over the Net autoload (transport), used by main/game_session.gd.
##
## Screens and Session never touch `multiplayer` directly: they ask for a room to be
## created or joined, publish gameplay events, and listen for the signals below. That is
## also where a future "hosted backend" or a LAN-only mode would be swapped in.

signal room_ready(snapshot: RoomSnapshot)
signal peer_joined(info: Dictionary)
signal peer_left(info: Dictionary)
signal host_changed(info: Dictionary)
signal story_event(type: String, payload: Dictionary)
signal server_error(text: String)
signal connection_changed(connected: bool, reason: String)
## The relay went away and this client is dialling it again (OI-07). `connection_changed` stays quiet
## while this is happening: a room that is about to come back should not be reported as a lost one.
signal reconnecting(attempt: int, total: int, wait_seconds: float, reason: String)
## What happened to the room after a lost connection (OI-07), as {"kind", ...}:
## "rejoined" - the room was still there and this phone is back in it;
## "recreating"/"recreated" - the room was gone and this phone started it again, so the code changed;
## "gone" - the room was gone and only whoever started it may start it again.
signal room_renewed(info: Dictionary)

var snapshot: RoomSnapshot = null

## The room this client wants back after a lost connection: its code, the name it joined as, the story
## and whether it was the host. A room dies with its members (ADR-0017), so the code is what this phone
## *asks* for - not a promise that the room is still there (OI-07).
var _wanted_room: Dictionary = {}

var _pending: Dictionary = {}
## "" while connected or after a give-up; "joining" while a re-join is in flight; "recreating" while a
## replacement room has been asked for.
var _rejoin_state: String = ""

## The code the room had before it was replaced, so a screen can say which one is dead.
var _lost_code: String = ""

## The sentence RoomManager answers a re-join with when the room is no longer there (OI-07).
const ROOM_GONE_TEXT := "no room with code"


func _init() -> void:
	Net.room_message.connect(_on_room_message)
	Net.opened.connect(_on_net_opened)
	Net.closed.connect(_on_net_closed)
	Net.reconnect_scheduled.connect(_on_net_reconnecting)


func my_id() -> int:
	return snapshot.my_id if snapshot != null else 0


func room_code() -> String:
	return snapshot.code if snapshot != null else ""


func is_host() -> bool:
	return snapshot != null and snapshot.i_am_host()


func player_names() -> PackedStringArray:
	return snapshot.names() if snapshot != null else PackedStringArray()


## Returns {"ok": bool, "pending": bool, "reason": String}. Connection is asynchronous,
## so ok=true means "requested"; room_ready tells you the room actually exists.
##
## Both handshake calls announce what this app understands about group progress (ADR-0015), because
## a client that predates cursor ownership would publish its own cursor and fight the host for it.
func create_room(story_id: String, player_name: String, app_version: String = "") -> Dictionary:
	_remember_room("", player_name, story_id, app_version, true)
	return _request(NetMsg.TYPE_CREATE, _handshake({
		"story_id": story_id,
		"name": player_name,
	}, app_version))


func join_room(code: String, player_name: String, app_version: String = "") -> Dictionary:
	var normalized := RoomCode.normalize(code)
	if normalized.is_empty():
		return {"ok": false, "reason": "join code must be 6 letters/digits"}
	_remember_room(normalized, player_name, "", app_version, false)
	return _request(NetMsg.TYPE_JOIN, _handshake({
		"code": normalized,
		"name": player_name,
	}, app_version))


## Records the room this client wants to stay in, and tells the transport that a room is wanted - which
## is what makes a lost socket worth dialling again (OI-07). `code` is empty for a create, because the
## relay has not handed one out yet.
func _remember_room(code: String, player_name: String, story_id: String, app_version: String, was_host: bool) -> void:
	_wanted_room = {
		"code": code,
		"name": player_name,
		"story_id": story_id,
		"app_version": app_version,
		"was_host": was_host,
	}
	_rejoin_state = ""
	Net.want_room(true)


func wanted_room() -> Dictionary:
	return _wanted_room


## Whether this client is in the middle of getting its room back (OI-07).
func rejoining() -> bool:
	return not _rejoin_state.is_empty()


## Pressing the room again by hand, after this client stopped dialling it (OI-31). The code this phone
## remembers and the name it joined as are enough: `_request` dials with a whole fresh retry budget, and
## a relay that no longer has the room answers with the refusal that makes a host restart its own room -
## which only a room's first phone may do (ADR-0016).
func retry_room() -> Dictionary:
	var code := String(_wanted_room.get("code", ""))
	if not code.is_empty():
		return _rejoin_request()
	if not bool(_wanted_room.get("was_host", false)):
		return {"ok": false, "reason": "this phone has no room code to go back to"}
	# A create that never got a `room_state` back has no code to ask for, so this phone has to ask for
	# the room from the beginning - and it is the one phone allowed to.
	return create_room(
		String(_wanted_room.get("story_id", "")),
		String(_wanted_room.get("name", "")),
		String(_wanted_room.get("app_version", ""))
	)


func _handshake(payload: Dictionary, app_version: String) -> Dictionary:
	payload[NetMsg.FIELD_GROUP_PROTOCOL] = NetMsg.GROUP_PROTOCOL
	payload[NetMsg.FIELD_APP_VERSION] = app_version if not app_version.is_empty() else "unknown"
	return payload


func leave_room() -> void:
	Net.send(NetMsg.TYPE_LEAVE, {})
	snapshot = null
	# A player who chose to leave is not a player whose relay fell over: nothing is dialled again until
	# this client asks for a room (OI-07).
	_wanted_room.clear()
	_rejoin_state = ""
	Net.want_room(false)


## The host announces that play has begun, including the starting state so late
## joiners land on the same page.
func announce_started(story_state: Dictionary, progress: Dictionary) -> Error:
	if snapshot == null:
		return ERR_UNCONFIGURED
	return Net.send(NetMsg.TYPE_GAME_STARTED, {
		"story_id": snapshot.story_id,
		"story_state": story_state,
		"progress": progress,
	})


## The host's only privilege: publishing where the group stands. A member never calls this -
## everything else it does is a fact about itself (ADR-0015).
func publish_cursor(step_id: String, progress: Dictionary, story_state: Dictionary) -> Error:
	if snapshot == null:
		return ERR_UNCONFIGURED
	return Net.send(NetMsg.TYPE_STEP_ADVANCED, {
		"story_id": snapshot.story_id,
		"step_id": step_id,
		"progress": progress,
		"story_state": story_state,
	})


func publish_event(type: String, payload: Dictionary = {}) -> Error:
	return Net.send(type, payload)


func _request(type: String, payload: Dictionary) -> Dictionary:
	_pending = {"type": type, "payload": payload}
	if Net.is_connected_to_server():
		return _flush_pending()

	var error := Net.connect_to_server("", true)
	if error != OK:
		if Net.is_reconnecting():
			# The transport is dialling again, so this request stays queued: the room is asked for as
			# soon as a dial lands (OI-07). Reporting it as a failure here would be a lie about a retry
			# that is already scheduled.
			return {"ok": true, "pending": true, "reason": "the relay is unreachable; this phone is dialling it again"}
		_pending.clear()
		return {"ok": false, "reason": Net.connect_error if not Net.connect_error.is_empty() else "could not reach the relay"}
	return {"ok": true, "pending": true, "reason": "connecting to relay"}


func _flush_pending() -> Dictionary:
	if _pending.is_empty():
		return {"ok": true}
	var type := String(_pending["type"])
	var payload: Dictionary = _pending["payload"]
	_pending.clear()
	var error := Net.send(type, payload)
	if error != OK:
		return {"ok": false, "reason": "could not send %s (%s)" % [type, error_string(error)]}
	return {"ok": true, "pending": true, "reason": "requested %s" % type}


## The request that puts this client back in the room it lost: `join_room` with the remembered code, and
## never `create_room`. Starting a room is the one thing only its first phone may do - a second phone
## inventing a room would split the group in two (ADR-0015, OI-07).
func _rejoin_request() -> Dictionary:
	var code := String(_wanted_room.get("code", ""))
	if code.is_empty():
		# A create that never got a `room_state` has no code to go back to; the pending request already
		# carries it.
		return {"ok": true, "reason": "no room to re-join yet"}
	_rejoin_state = "joining"
	return _request(NetMsg.TYPE_JOIN, _handshake({
		"code": code,
		"name": String(_wanted_room.get("name", "")),
	}, String(_wanted_room.get("app_version", ""))))


## The room this client lost is not there any more - a room dies with its members, and a relay restart
## empties every one of them (ADR-0017). Only the phone that started that room may start it again, and then
## the code it publishes is new, which the group has to be told about.
func _note_room_gone(reason: String) -> void:
	_rejoin_state = ""
	var old_code := String(_wanted_room.get("code", ""))
	if not bool(_wanted_room.get("was_host", false)):
		room_renewed.emit({"kind": "gone", "code": old_code, "reason": reason})
		server_error.emit("%s - ask whoever started the room for a new code" % reason)
		return

	_lost_code = old_code
	var restarted := _request(NetMsg.TYPE_CREATE, _handshake({
		"story_id": String(_wanted_room.get("story_id", "")),
		"name": String(_wanted_room.get("name", "")),
	}, String(_wanted_room.get("app_version", ""))))
	if not bool(restarted.get("ok", false)):
		room_renewed.emit({"kind": "gone", "code": old_code, "reason": reason})
		server_error.emit(String(restarted.get("reason", "could not start the room again")))
		return
	_rejoin_state = "recreating"
	room_renewed.emit({"kind": "recreating", "code": old_code, "reason": reason})


func _on_net_reconnecting(attempt: int, total: int, wait_seconds: float, reason: String) -> void:
	Log.info("SessionClient: relay lost (%s); dialling again in %.1fs, retry %d of %d" % [
		reason, wait_seconds, attempt, total
	], "SessionClient")
	reconnecting.emit(attempt, total, wait_seconds, reason)


func _on_net_opened(info: Dictionary) -> void:
	Log.info("SessionClient: relay opened (%s)" % str(info.get("url", "")), "SessionClient")
	connection_changed.emit(true, "")
	if not _pending.is_empty():
		var result := _flush_pending()
		if not bool(result.get("ok", false)):
			server_error.emit(String(result.get("reason", "request failed")))
		return
	if bool(info.get("retried", false)):
		# Nothing was queued, so this dial is the transport's own retry: ask for the room this client
		# was in rather than waiting for a button to be pressed (OI-07).
		var rejoin := _rejoin_request()
		if not bool(rejoin.get("ok", false)):
			_note_room_gone(String(rejoin.get("reason", "could not re-join the room")))


func _on_net_closed(reason: String) -> void:
	# Only reached when the transport gave up or the app closed it deliberately: while a retry is
	# pending, `reconnecting` is what the app hears instead (OI-07).
	snapshot = null
	_rejoin_state = ""
	connection_changed.emit(false, reason)


func _on_room_message(msg: Dictionary) -> void:
	var type := NetMsg.type_of(msg)
	var payload := NetMsg.payload_of(msg)

	match type:
		NetMsg.TYPE_ROOM_STATE:
			var previous := snapshot
			var next := RoomSnapshot.from_payload(payload)
			var joined_ids: PackedInt32Array = []
			if snapshot != null:
				for peer_id: int in next.members:
					if not snapshot.has_member(peer_id):
						joined_ids.append(peer_id)
			snapshot = next
			# A room_state is the answer to a re-join (or to a replacement room), so it settles what a
			# dropped connection ended up meaning (OI-07).
			var renewed: Dictionary = _settle_rejoin(next)
			room_ready.emit(snapshot)
			for peer_id: int in joined_ids:
				peer_joined.emit({"peer_id": peer_id, "name": snapshot.member_name(peer_id)})
			_announce_host_change(previous, next)
			if not renewed.is_empty():
				room_renewed.emit(renewed)
		NetMsg.TYPE_PEER_LEFT:
			# Joins are derived from the snapshot diff above; the relay announces leaves
			# explicitly because the name is worth showing while the row disappears.
			peer_left.emit({
				"peer_id": int(payload.get("peer_id", 0)),
				"name": String(payload.get("name", "a player")),
			})
		NetMsg.TYPE_GAME_STARTED, NetMsg.TYPE_STEP_SOLVED, NetMsg.TYPE_STEP_FAILED, \
		NetMsg.TYPE_STEP_ADVANCED, NetMsg.TYPE_HINT_USED, NetMsg.TYPE_FALLBACK_CONFIRMED, \
		NetMsg.TYPE_ADVANCE_REQUEST, NetMsg.TYPE_STORY_UNAVAILABLE:
			if type == NetMsg.TYPE_STEP_ADVANCED:
				_merge_progress(payload)
			story_event.emit(type, payload)
		NetMsg.TYPE_ERROR:
			var text := String(payload.get("message", "relay error"))
			if not _rejoin_state.is_empty():
				# A relay that answers a re-join with a refusal has answered it: say what it said instead
				# of letting the player watch a lobby that never fills (OI-07).
				if text.contains(ROOM_GONE_TEXT):
					_note_room_gone(text)
				else:
					_rejoin_state = ""
					Log.warn(text, "SessionClient")
					server_error.emit(text)
				return
			Log.warn(text, "SessionClient")
			server_error.emit(text)
		_:
			Log.warn("SessionClient: unhandled message type '%s'" % type, "SessionClient")


## Records which room this client is in, and answers a re-join that was in flight (OI-07). Returns {}
## for an ordinary room_state, and the `{kind, ...}` a screen should say out loud when this room_state is
## the reply to a lost connection.
func _settle_rejoin(next: RoomSnapshot) -> Dictionary:
	if next == null:
		return {}
	var my_name := next.member_name(next.my_id)
	if _wanted_room.is_empty():
		_remember_room(next.code, my_name, next.story_id, "", next.i_am_host())
		return {}

	_wanted_room["code"] = next.code
	_wanted_room["story_id"] = next.story_id
	_wanted_room["was_host"] = next.i_am_host()
	if String(_wanted_room.get("name", "")).is_empty():
		_wanted_room["name"] = my_name

	match _rejoin_state:
		"joining":
			_rejoin_state = ""
			return {
				"kind": "rejoined",
				"code": next.code,
				"story_id": next.story_id,
				"i_am_host": next.i_am_host(),
			}
		"recreating":
			_rejoin_state = ""
			return {
				"kind": "recreated",
				"old_code": _lost_code,
				"code": next.code,
				"story_id": next.story_id,
				"i_am_host": true,
			}
	return {}


func _merge_progress(payload: Dictionary) -> void:
	if snapshot == null:
		return
	if payload.has("progress"):
		snapshot.progress = payload["progress"] as Dictionary
	if payload.has("story_state"):
		snapshot.story_state = payload["story_state"] as Dictionary


## Who moves the group is decided by the snapshot (ADR-0015), so a host change is read from the
## snapshot instead of from a message of its own - which also means a phone that rejoins mid-change, or
## one that was never told, still learns it. The signal exists because a room has to be able to say it.
func _announce_host_change(previous: RoomSnapshot, next: RoomSnapshot) -> void:
	if previous == null or next == null:
		return
	if next.host_peer_id == previous.host_peer_id:
		return
	host_changed.emit({
		"host_peer_id": next.host_peer_id,
		"name": next.member_name(next.host_peer_id),
		"reason": next.host_change_reason,
		"i_am_new_host": next.i_am_host(),
	})