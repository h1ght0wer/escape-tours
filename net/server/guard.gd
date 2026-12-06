class_name RelayGuard
extends RefCounted
## Rate and size limits for the relay.
##
## Not anti-cheat — this is availability protection for a small hobby server: a runaway
## client must not be able to flood a room with messages or blow up memory with a huge
## payload. Answer authority deliberately lives client-side for this game (see
## engine/story/answer_checker.gd and docs/decisions/ADR-0002-client-side-answers.md).

const MESSAGES_PER_WINDOW := 20
const WINDOW_SECONDS := 2.0
const MAX_ROOMS := 40
const MAX_MEMBERS_PER_ROOM := 8
const MAX_MESSAGE_BYTES := NetMsg.MAX_MESSAGE_BYTES
const MAX_NAME_LENGTH := 24

var _timestamps: Dictionary = {}


## Returns "" when allowed, otherwise a human-readable reason to send back as an error.
func allow_message(peer_id: int) -> String:
	# Monotonic time: a wall clock that jumps (NTP correction, DST, a phone resuming from
	# suspend) must not widen or collapse the rate window (code review, June 2026).
	var now := float(Time.get_ticks_usec()) / 1_000_000.0
	var window: Array = _timestamps.get(peer_id, [])
	var recent: Array = []
	for stamp: Variant in window:
		if now - float(stamp) <= WINDOW_SECONDS:
			recent.append(stamp)
	if recent.size() >= MESSAGES_PER_WINDOW:
		return "sending too fast (limit %d messages per %ds)" % [MESSAGES_PER_WINDOW, int(WINDOW_SECONDS)]
	recent.append(now)
	_timestamps[peer_id] = recent
	return ""


func allow_message_size(byte_count: int) -> String:
	if byte_count > MAX_MESSAGE_BYTES:
		return "message is too large (%d bytes, max %d)" % [byte_count, MAX_MESSAGE_BYTES]
	return ""


func allow_new_room(room_count: int) -> String:
	if room_count >= MAX_ROOMS:
		return "server is full (%d rooms)" % MAX_ROOMS
	return ""


func allow_join(member_count: int) -> String:
	if member_count >= MAX_MEMBERS_PER_ROOM:
		return "room is full (%d players max)" % MAX_MEMBERS_PER_ROOM
	return ""


func clean_name(raw_name: String) -> String:
	var name := raw_name.strip_edges().replace("\n", " ")
	# Keep the payload JSON-safe and the lobby row readable on a phone.
	var safe := ""
	for i in name.length():
		var character := name[i]
		if character == "\"" or character == "\\" or character == "\r":
			continue
		safe += character
	safe = safe.substr(0, MAX_NAME_LENGTH)
	if safe.strip_edges().is_empty():
		return "player"
	return safe.strip_edges()


func forget(peer_id: int) -> void:
	_timestamps.erase(peer_id)