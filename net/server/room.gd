class_name Room extends Node
## One room inside the relay.
##
## The relay is a relay: it keeps the member list and the latest shared story progress so
## a rejoining phone lands on the right step, and it fans gameplay events out to the rest
## of the room. It does not decide whether an answer is correct - see
## docs/decisions/ADR-0002-client-side-answers.md.

var code: String = ""
var snapshot: RoomSnapshot = null
var ws: WsServer = null
var guard: RelayGuard = null
var created_at: float = 0.0
var last_activity: float = 0.0

## When the host last moved the group, which member is waiting for it, and when the room last changed
## hands. The host is the only writer of the cursor (ADR-0015), so these are how the relay notices a
## host that is still connected but no longer answering - a phone that hung without dropping its
## WebSocket, which is the one way a room can now stall.
var last_cursor_at: float = 0.0
var pending_request: Dictionary = {}
var last_handover_at: float = 0.0

## Client-reported errors (`client_error`, docs/ops/monitoring.md): how many of this room's members
## have logged problems since the room was created, and the newest one as sent. The relay never
## fans these out to the room - they are diagnostics for the monitoring endpoint, not gameplay.
var client_errors := 0
var last_client_error: Dictionary = {}


func setup(p_code: String, p_story_id: String, p_ws: WsServer, p_guard: RelayGuard) -> void:
	code = p_code
	ws = p_ws
	guard = p_guard
	snapshot = RoomSnapshot.new()
	snapshot.code = p_code
	snapshot.story_id = p_story_id
	created_at = Time.get_unix_time_from_system()
	last_activity = created_at
	name = "Room_%s" % p_code


## Returns "" on success, otherwise the reason the join was refused.
func join(peer_id: int, player_name: String) -> String:
	if guard != null:
		var limit_reason := guard.allow_join(snapshot.member_count())
		if not limit_reason.is_empty():
			return limit_reason

	var clean_name := guard.clean_name(player_name) if guard != null else player_name
	snapshot.upsert_member(peer_id, clean_name)
	if snapshot.host_peer_id == 0:
		snapshot.host_peer_id = peer_id
	touch(peer_id)

	Log.info("Room %s: peer %d joined as '%s'" % [code, peer_id, clean_name], "Room")
	broadcast_state()
	return ""


func leave(peer_id: int) -> Dictionary:
	if snapshot == null or not snapshot.has_member(peer_id):
		return {"left": false, "empty": snapshot != null and snapshot.member_count() == 0}

	var name_left := snapshot.member_name(peer_id)
	snapshot.remove_member(peer_id)
	if guard != null:
		guard.forget(peer_id)
	if snapshot.host_peer_id == peer_id:
		snapshot.host_peer_id = _pick_host()
		if snapshot.host_peer_id != 0:
			snapshot.host_change_reason = RoomSnapshot.CHANGE_LEFT

	Log.info("Room %s: '%s' (peer %d) left" % [code, name_left, peer_id], "Room")
	broadcast(NetMsg.make(NetMsg.TYPE_PEER_LEFT, {"peer_id": peer_id, "name": name_left}))
	broadcast_state()
	return {"left": true, "empty": snapshot.member_count() == 0}


func touch(peer_id: int) -> void:
	snapshot.touch(peer_id)
	last_activity = Time.get_unix_time_from_system()


## Records the group's cursor. Only ever called for a cursor event, which `RoomManager` accepts from
## the host alone (ADR-0015) - a member's fact never reaches here.
func note_progress(progress: Dictionary, story_state: Dictionary) -> void:
	if not progress.is_empty():
		snapshot.progress = progress
	if not story_state.is_empty():
		snapshot.story_state = story_state
	note_cursor()


## The host moved the group. That is the room's heartbeat, and it also clears any request that was
## waiting for the host, because it has now been answered.
func note_cursor() -> void:
	last_cursor_at = Time.get_unix_time_from_system()
	last_activity = last_cursor_at
	pending_request.clear()


## The room has started. `RoomManager` only calls this for a `game_started` it took from the host,
## because starting the group is a cursor event (ADR-0015).
func mark_started(by_peer_id: int) -> void:
	snapshot.started = true
	snapshot.host_peer_id = by_peer_id if snapshot.host_peer_id == 0 else snapshot.host_peer_id
	note_cursor()


## A member asked to move the group. The clock for "the host is not answering" starts here and not at
## the last cursor, because a group sitting on a step for ten minutes is a group thinking, not a room
## that has stalled.
func mark_request(peer_id: int) -> void:
	pending_request = {"by": peer_id, "at": Time.get_unix_time_from_system()}


## Seconds the waiting request has been waiting, or -1.0 when nothing is waiting.
func request_age() -> float:
	if pending_request.is_empty():
		return -1.0
	return Time.get_unix_time_from_system() - float(pending_request["at"])


func pending_requester() -> int:
	return int(pending_request.get("by", 0))


## Seconds since this room last changed hands, or -1.0 when it never has.
func handover_age() -> float:
	if last_handover_at <= 0.0:
		return -1.0
	return Time.get_unix_time_from_system() - last_handover_at


## Give the right to move the group to the member that asked for it. The relay still judges nothing
## about the story (ADR-0002) - it decides only who may write the cursor - but the new host must be
## visible: every phone gets a fresh snapshot, so its member list moves the `host` label and the app
## can say out loud who is moving the group.
func hand_host_to(peer_id: int, reason: String = RoomSnapshot.CHANGE_STALLED) -> bool:
	if snapshot == null or not snapshot.members.has(peer_id) or snapshot.is_host(peer_id):
		return false
	var previous := snapshot.host_peer_id
	snapshot.host_peer_id = peer_id
	snapshot.host_change_reason = reason
	last_handover_at = Time.get_unix_time_from_system()
	note_cursor()
	Log.warn(
		"Room %s: host %d stopped answering; peer %d ('%s') now moves the group"
		% [code, previous, peer_id, snapshot.member_name(peer_id)],
		"Room",
	)
	broadcast_state()
	return true


func send_to(peer_id: int, msg: Dictionary) -> void:
	if ws != null:
		ws.send(peer_id, msg)


func broadcast(msg: Dictionary, except_peer_id: int = 0) -> void:
	if ws != null:
		ws.broadcast(msg, except_peer_id)


func send_room_state_to(peer_id: int) -> void:
	send_to(peer_id, NetMsg.make(NetMsg.TYPE_ROOM_STATE, snapshot.payload(peer_id)))


## Every member gets its own copy of the snapshot. A client cannot know its own peer id on
## the relay, so one shared message (payload(0)) would leave every phone believing
## `my_id == 0` - and therefore that it is not the host.
func broadcast_state() -> void:
	if snapshot == null:
		return
	for peer_id: int in snapshot.members.keys():
		send_room_state_to(peer_id)


func is_member(peer_id: int) -> bool:
	return snapshot != null and snapshot.has_member(peer_id)


func member_count() -> int:
	return snapshot.member_count() if snapshot != null else 0


func is_empty() -> bool:
	return member_count() == 0


## Members that have not pinged recently. A WebSocket connection can also just vanish
## without a disconnect callback (mobile networks), so presence has to expire.
func expired_members(timeout_s: float) -> PackedInt32Array:
	return snapshot.stale_peers(timeout_s)


func idle_seconds() -> float:
	return Time.get_unix_time_from_system() - last_activity


func describe() -> String:
	return snapshot.describe() if snapshot != null else "room %s (no snapshot)" % code


## Counts a problem a member's phone reported (TYPE_CLIENT_ERROR). Bounded by the relay's own
## rate guard (guard.gd); the payload is kept as sent, minus whatever the transport refused.
func note_client_error(payload: Dictionary) -> void:
	client_errors += 1
	last_client_error = {
		"message": NetMsg.trim_reason(String(payload.get("message", ""))),
		"context": String(payload.get("context", "")),
		"stage": String(payload.get("stage", "")),
		"version": String(payload.get("version", "")),
		"at": Time.get_unix_time_from_system(),
	}


## What the monitoring endpoint shows for this room (docs/ops/monitoring.md).
func monitor_payload() -> Dictionary:
	return {
		"code": code,
		"members": member_count(),
		"started": snapshot.started if snapshot != null else false,
		"host": snapshot.host_peer_id if snapshot != null else 0,
		"created_at": created_at,
		"idle_seconds": idle_seconds(),
		"client_errors": client_errors,
		"last_client_error": last_client_error,
	}


## Host hand-off: earliest remaining member by join time keeps the lobby/host role.
func _pick_host() -> int:
	var best_id := 0
	var best_stamp := INF
	for peer_id: int in snapshot.members:
		var stamp := float((snapshot.members[peer_id] as Dictionary).get("joined_at", 0.0))
		if stamp < best_stamp:
			best_stamp = stamp
			best_id = peer_id
	return best_id