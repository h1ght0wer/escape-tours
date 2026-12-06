class_name NetMsg
extends RefCounted
## The wire format between client and relay server.
##
## Transport is WebSocketMultiplayerPeer; the payload is JSON bytes sent with
## `multiplayer.send_bytes()` rather than RPCs. A plain JSON envelope means the relay
## does not have to mirror the client's scene tree, the protocol can be inspected with
## curl/websocat, and a future hosted backend (Node/Go) can implement the same messages.
##
## Envelope: { "v": 1, "t": "<type>", "p": { ...payload... }, "ts": <unix ms>, "from": <peer id> }
##
## Two versions are announced, on purpose, because they mean different things (ADR-0015): "v" is the
## framing, which has not changed, and "group_protocol" is what a client understands about who may
## move the group - 1 let any member publish a cursor, 2 says only the host does.

const PROTOCOL_VERSION := 1
const MAX_MESSAGE_BYTES := 16384

## What this client understands about group progress (ADR-0015). Sent in create_room and join_room,
## checked against RoomManager.MIN_GROUP_PROTOCOL: an app that predates cursor ownership is refused
## at the door with a sentence it can show, instead of quietly fighting the host for the cursor.
const GROUP_PROTOCOL := 2
const FIELD_GROUP_PROTOCOL := "group_protocol"
const FIELD_APP_VERSION := "app_version"

## A refusal reason is shown to a whole room, so it is kept short and free of the long validator
## output, which stays on the phone that produced it (ADR-0014).
const MAX_REASON_LENGTH := 160

const TYPE_CREATE := "create_room"
const TYPE_JOIN := "join_room"
const TYPE_LEAVE := "leave_room"
const TYPE_ROOM_STATE := "room_state"
const TYPE_PEER_JOINED := "peer_joined"
const TYPE_PEER_LEFT := "peer_left"
const TYPE_GAME_STARTED := "game_started"
const TYPE_STEP_ADVANCED := "step_advanced"
const TYPE_STEP_SOLVED := "step_solved"
const TYPE_STEP_FAILED := "step_failed"
const TYPE_HINT_USED := "hint_used"
const TYPE_FALLBACK_CONFIRMED := "fallback_confirmed"
const TYPE_ADVANCE_REQUEST := "advance_requested"
const TYPE_STORY_UNAVAILABLE := "story_unavailable"
const TYPE_ERROR := "error"
const TYPE_CLIENT_ERROR := "client_error"
## Verbose debug events (net/debug/debug_logger.gd): a click and a log line, shipped to the
## relay while a developer has verbose logging switched on. Never relayed to the room.
const TYPE_DEBUG_CLICK := "debug_click"
const TYPE_DEBUG_LOG := "debug_log"
const TYPE_PING := "ping"
const TYPE_PONG := "pong"

## Types the server accepts from a client.
const CLIENT_TYPES: Array[String] = [
	TYPE_CREATE, TYPE_JOIN, TYPE_LEAVE, TYPE_GAME_STARTED, TYPE_STEP_ADVANCED,
	TYPE_STEP_SOLVED, TYPE_STEP_FAILED, TYPE_HINT_USED, TYPE_FALLBACK_CONFIRMED,
	TYPE_ADVANCE_REQUEST, TYPE_STORY_UNAVAILABLE, TYPE_CLIENT_ERROR, TYPE_PING,
	TYPE_DEBUG_CLICK, TYPE_DEBUG_LOG,
]

## Types the relay broadcasts to the rest of the room.
const RELAYED_TYPES: Array[String] = [
	TYPE_GAME_STARTED, TYPE_STEP_ADVANCED, TYPE_STEP_SOLVED, TYPE_STEP_FAILED,
	TYPE_HINT_USED, TYPE_FALLBACK_CONFIRMED, TYPE_ADVANCE_REQUEST, TYPE_STORY_UNAVAILABLE,
]

## Cursor events carry the group's story state and may only be published by the host
## (ADR-0015). Fact events describe one member's action, never carry a cursor, and may come from
## anybody in the room.
const CURSOR_TYPES: Array[String] = [TYPE_GAME_STARTED, TYPE_STEP_ADVANCED]
const FACT_TYPES: Array[String] = [
	TYPE_STEP_SOLVED, TYPE_STEP_FAILED, TYPE_HINT_USED, TYPE_FALLBACK_CONFIRMED,
	TYPE_ADVANCE_REQUEST, TYPE_STORY_UNAVAILABLE,
]

## The keys the relay is willing to carry for each gameplay type. A client that (through a
## bug or on purpose) puts something else in a payload does not get to ship it to the rest
## of the room - see docs/decisions/ADR-0002-client-side-answers.md.
const RELAY_PAYLOAD_KEYS: Dictionary = {
	TYPE_GAME_STARTED: ["story_id", "progress", "story_state"],
	TYPE_STEP_ADVANCED: ["story_id", "step_id", "by", "progress", "story_state"],
	# No progress or story_state here: a fact about one member must not double as a cursor
	# (ADR-0015). Nothing ever read them, so they were payload bytes and a stale-cursor channel.
	TYPE_STEP_SOLVED: ["story_id", "step_id", "kind", "by"],
	TYPE_STEP_FAILED: ["story_id", "step_id", "kind", "by", "tries"],
	TYPE_HINT_USED: ["story_id", "step_id", "hint_index", "by"],
	TYPE_FALLBACK_CONFIRMED: ["story_id", "step_id", "by"],
	TYPE_ADVANCE_REQUEST: ["story_id", "step_id", "by"],
	TYPE_STORY_UNAVAILABLE: ["story_id", "reason", "by"],
	# A client-reported error is diagnostic material, not gameplay: the relay counts it for the
	# monitoring endpoint (docs/ops/monitoring.md) and never fans it out to the room.
	TYPE_CLIENT_ERROR: ["message", "context", "stage", "version"],
	# Verbose debug events are the same kind of material, and the relay keeps them the same
	# bounded way: only these keys survive, so a client cannot ship a big blob to the relay.
	TYPE_DEBUG_CLICK: ["name", "path", "version"],
	TYPE_DEBUG_LOG: ["level", "message", "context", "version"],
}

## Never relayed anywhere, at any depth. Answers are checked on the phones, so a packet
## sniffed on the group's hotspot must not be a walk-through.
const SENSITIVE_KEYS: Array[String] = ["answer", "answers", "solution", "solutions", "expected", "verify", "passcode"]


static func make(type: String, payload: Dictionary = {}) -> Dictionary:
	return {
		"v": PROTOCOL_VERSION,
		"t": type,
		"p": payload,
		"ts": int(Time.get_unix_time_from_system() * 1000.0),
	}


static func encode(msg: Dictionary) -> PackedByteArray:
	return JSON.stringify(msg).to_utf8_buffer()


## Returns an empty Dictionary for a malformed message; callers must check `t`.
static func decode(bytes: PackedByteArray) -> Dictionary:
	if bytes.size() > MAX_MESSAGE_BYTES:
		return {}
	var parsed: Variant = JSON.parse_string(bytes.get_string_from_utf8())
	if not (parsed is Dictionary):
		return {}
	var msg: Dictionary = parsed as Dictionary
	if not msg.has("t") or not msg.has("v"):
		return {}
	if int(msg["v"]) != PROTOCOL_VERSION:
		return {}
	if not (msg.get("p", {}) is Dictionary):
		msg["p"] = {}
	return msg


static func payload_of(msg: Dictionary) -> Dictionary:
	return msg.get("p", {}) as Dictionary


static func type_of(msg: Dictionary) -> String:
	return String(msg.get("t", ""))


static func is_client_type(type: String) -> bool:
	return CLIENT_TYPES.has(type)


static func is_relayed_type(type: String) -> bool:
	return RELAYED_TYPES.has(type)


static func is_cursor_type(type: String) -> bool:
	return CURSOR_TYPES.has(type)


static func is_fact_type(type: String) -> bool:
	return FACT_TYPES.has(type)


## Strips a client payload down to the documented keys for its type, and removes answer-ish
## keys at any depth. Returns a new Dictionary; the caller's payload is untouched.
static func sanitize(type: String, payload: Dictionary) -> Dictionary:
	var allowed: Variant = RELAY_PAYLOAD_KEYS.get(type, [])
	if not (allowed is Array):
		return {}
	var clean: Dictionary = {}
	for key: String in (allowed as Array):
		if not payload.has(key):
			continue
		var value: Variant = payload[key]
		# A reason is text a whole room will read, so the relay bounds it as well: one old or broken
		# client must not be able to send its whole log to eight phones (ADR-0015).
		if key == "reason" and value is String:
			clean[key] = trim_reason(String(value))
		else:
			clean[key] = _sanitize_value(value)
	return clean


static func is_sensitive_key(key: String) -> bool:
	return SENSITIVE_KEYS.has(key.to_lower())


static func _sanitize_value(value: Variant) -> Variant:
	if value is Dictionary:
		var clean: Dictionary = {}
		for key: String in (value as Dictionary):
			if is_sensitive_key(key):
				continue
			clean[key] = _sanitize_value((value as Dictionary)[key])
		return clean
	if value is Array:
		var clean_array: Array = []
		for entry: Variant in (value as Array):
			clean_array.append(_sanitize_value(entry))
		return clean_array
	return value


static func error_message(text: String) -> Dictionary:
	return make(TYPE_ERROR, {"message": text})


## A reason that leaves a phone for the whole room: one line, bounded, no newlines. The long version
## stays where it was produced - on the problem screen of the device that refused (ADR-0014).
static func trim_reason(text: String) -> String:
	var words: PackedStringArray = []
	for line: String in text.split("\n"):
		for word: String in line.split(" ", false):
			words.append(word)
	var clean := " ".join(words)
	if clean.length() > MAX_REASON_LENGTH:
		return clean.substr(0, MAX_REASON_LENGTH - 3) + "..."
	return clean


static func summary(msg: Dictionary) -> String:
	var payload := payload_of(msg)
	var keys: PackedStringArray = []
	for key: String in payload:
		keys.append(key)
	keys.sort()
	return "%s (%s)" % [type_of(msg), ", ".join(keys)]