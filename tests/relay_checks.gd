extends Node
## Relay checks: room lifecycle, fan-out, guards and message framing.
##
## Run with: tools/run_checks.sh
## (or godot --headless --path . res://tests/relay_checks.tscn)
## No sockets are involved: the room manager is driven through a recording stand-in for
## WsServer, so the checks are deterministic and need no ports or second process.

## Stands in for the WebSocket server so every message the relay sends is visible.
class RecordingServer extends WsServer:
	var sent: Array[Dictionary] = []

	func start(p_port: int, bind_ipv4: String = "*", tls_options: TLSOptions = null) -> bool:
		# Deliberately never binds a port: these checks test relay logic, not transport.
		return true

	func send(peer_id: int, msg: Dictionary) -> Error:
		sent.append({"to": peer_id, "except": 0, "type": NetMsg.type_of(msg), "payload": NetMsg.payload_of(msg)})
		return OK

	func broadcast(msg: Dictionary, except_peer_id: int = 0) -> void:
		sent.append({"to": 0, "except": except_peer_id, "type": NetMsg.type_of(msg), "payload": NetMsg.payload_of(msg)})

	## Most recent match: a test usually asks "what did the relay last tell this peer?".
	func last_to(peer_id: int, type: String) -> Dictionary:
		for index in range(sent.size() - 1, -1, -1):
			var entry: Dictionary = sent[index]
			if int(entry["to"]) == peer_id and String(entry["type"]) == type:
				return entry
		return {}

	func last_broadcast(type: String) -> Dictionary:
		for index in range(sent.size() - 1, -1, -1):
			var entry: Dictionary = sent[index]
			if int(entry["to"]) == 0 and String(entry["type"]) == type:
				return entry
		return {}

	func count_of(type: String) -> int:
		var total := 0
		for entry: Dictionary in sent:
			if String(entry["type"]) == type:
				total += 1
		return total


var checks := CheckReport.new("relay")
var server: RecordingServer = null
var manager: RoomManager = null


func _ready() -> void:
	server = RecordingServer.new()
	server.name = "RecordingServer"
	add_child(server)

	manager = RoomManager.new()
	manager.name = "RoomManager"
	add_child(manager)
	manager.ws = server

	_check_message_framing()
	_check_room_lifecycle()
	_check_shared_state_fanout()
	_check_progress_ownership()
	await _check_host_stall()
	_check_guards()
	_check_burst()
	_check_snapshot_payload()
	_check_monitor_endpoint()
	_check_debug_pipeline()
	_check_relay_stores_no_answers()
	_check_reconnect_policy()

	if checks.report() == 0:
		get_tree().quit(0)
		return
	Log.save_to_file()
	get_tree().quit(1)


## Every section starts from an empty relay so a leak from one check cannot hide a bug in
## the next.
func _reset_rooms() -> void:
	for peer_id: int in manager.peer_rooms.keys():
		manager.on_peer_disconnected(peer_id)
	for code: String in manager.rooms.keys():
		(manager.rooms[code] as Room).queue_free()
	manager.rooms.clear()
	manager.peer_rooms.clear()
	server.sent.clear()


func _check_message_framing() -> void:
	_reset_rooms()
	var msg := NetMsg.make(NetMsg.TYPE_JOIN, {"code": "ABCDEF", "name": "Ann"})
	var decoded: Dictionary = NetMsg.decode(NetMsg.encode(msg))
	checks.check_eq("messages survive encoding", NetMsg.type_of(decoded), NetMsg.TYPE_JOIN)
	checks.check_eq("payloads survive encoding", String(NetMsg.payload_of(decoded).get("code", "")), "ABCDEF")
	checks.check("malformed bytes decode to nothing", NetMsg.decode("not json".to_utf8_buffer()).is_empty())
	checks.check("a message without a type is rejected", NetMsg.decode(JSON.stringify({"v": 1}).to_utf8_buffer()).is_empty())
	checks.check("a wrong protocol version is rejected", NetMsg.decode(JSON.stringify({"v": 99, "t": "join"}).to_utf8_buffer()).is_empty())
	checks.check("client-only types are recognised", NetMsg.is_client_type(NetMsg.TYPE_STEP_SOLVED))
	checks.check("relay-only types are not accepted from a client", not NetMsg.is_client_type(NetMsg.TYPE_ROOM_STATE))
	checks.check("gameplay types are relayed", NetMsg.is_relayed_type(NetMsg.TYPE_FALLBACK_CONFIRMED))
	checks.check("the new fact types are relayed", NetMsg.is_relayed_type(NetMsg.TYPE_ADVANCE_REQUEST)
		and NetMsg.is_relayed_type(NetMsg.TYPE_STORY_UNAVAILABLE))

	# Cursor vs fact is the rule ADR-0015 rests on, so the classification itself is checked: a type
	# added later must be put in one of the two lists rather than defaulting to whichever is safer.
	checks.check("cursor types are the ones that carry the group's state",
		NetMsg.is_cursor_type(NetMsg.TYPE_GAME_STARTED) and NetMsg.is_cursor_type(NetMsg.TYPE_STEP_ADVANCED))
	checks.check("fact types never carry the group's state",
		not NetMsg.is_cursor_type(NetMsg.TYPE_STEP_SOLVED)
		and not NetMsg.is_cursor_type(NetMsg.TYPE_FALLBACK_CONFIRMED)
		and not NetMsg.is_cursor_type(NetMsg.TYPE_STORY_UNAVAILABLE))
	var fact_keys: Array = NetMsg.RELAY_PAYLOAD_KEYS[NetMsg.TYPE_STEP_SOLVED]
	checks.check("a fact payload carries no cursor to overwrite the host's",
		not fact_keys.has("story_state") and not fact_keys.has("progress"), str(fact_keys))
	for relayed: String in NetMsg.RELAYED_TYPES:
		checks.check("every relayed type is either a cursor or a fact: %s" % relayed,
			NetMsg.is_cursor_type(relayed) or NetMsg.is_fact_type(relayed))

	# A refusal reason travels to a whole room, so it is shortened where it is produced.
	var long_reason := "story needs app version 9.9.9; this app is 0.2.0 - update the app\n" + "x".repeat(400)
	var trimmed := NetMsg.trim_reason(long_reason)
	checks.check("a refusal reason stays one line", not trimmed.contains("\n"), trimmed)
	checks.check_eq("a refusal reason is shortened to what a phone can show",
		trimmed.length(), NetMsg.MAX_REASON_LENGTH)


func _payload_to(peer_id: int, type: String) -> Dictionary:
	return server.last_to(peer_id, type).get("payload", {}) as Dictionary


func _payload_broadcast(type: String) -> Dictionary:
	return server.last_broadcast(type).get("payload", {}) as Dictionary


## Every handshake in these checks announces the group protocol the relay requires
## (RoomManager.MIN_GROUP_PROTOCOL): an app that predates cursor ownership is refused at the door, so
## a check that wants a room has to sound like a current app. _check_progress_ownership proves the
## refusal half separately.
func _create(peer_id: int, story_id: String, player_name: String) -> void:
	manager.handle_client(peer_id, NetMsg.make(NetMsg.TYPE_CREATE, {
		"story_id": story_id,
		"name": player_name,
		NetMsg.FIELD_GROUP_PROTOCOL: NetMsg.GROUP_PROTOCOL,
		NetMsg.FIELD_APP_VERSION: AppVersion.current(),
	}))


func _join(peer_id: int, code: String, player_name: String) -> void:
	manager.handle_client(peer_id, NetMsg.make(NetMsg.TYPE_JOIN, {
		"code": code,
		"name": player_name,
		NetMsg.FIELD_GROUP_PROTOCOL: NetMsg.GROUP_PROTOCOL,
		NetMsg.FIELD_APP_VERSION: AppVersion.current(),
	}))


func _check_room_lifecycle() -> void:
	_reset_rooms()
	_create(101, "harbour_windows", "Ann")
	checks.check_eq("create opens exactly one room", manager.room_count(), 1)
	if manager.rooms.is_empty():
		return

	var code := String(manager.rooms.keys()[0])
	var room: Room = manager.rooms[code]
	checks.check("room code is a speakable code", RoomCode.is_valid(code), code)
	checks.check_eq("creator becomes host", room.snapshot.host_peer_id, 101)
	checks.check_eq("room starts with one member", room.member_count(), 1)
	checks.check_eq("host is told its own id", int(_payload_to(101, NetMsg.TYPE_ROOM_STATE).get("you", 0)), 101)
	checks.check_eq("room remembers its story", room.snapshot.story_id, "harbour_windows")

	_create(101, "harbour_windows", "Ann")
	checks.check("a player cannot open a second room", manager.room_count() == 1)

	_join(202, code, "Bo")
	checks.check_eq("join adds a member", room.member_count(), 2)
	var joined := _payload_to(202, NetMsg.TYPE_ROOM_STATE)
	checks.check_eq("joiner is told its real id (a client cannot see its own)", int(joined.get("you", 0)), 202)
	checks.check("joiner receives the roster", (joined.get("members", {}) as Dictionary).has("202"))
	checks.check_eq("join code survives", String(joined.get("code", "")), code)

	_join(303, "ZZZZZZ", "Cee")
	checks.check("joining an unknown code is refused", not _payload_to(303, NetMsg.TYPE_ERROR).is_empty())
	checks.check_eq("a refused join does not create a room", manager.room_count(), 1)

	_join(303, "abc-12", "Cee")
	checks.check("a malformed join code is refused", not _payload_to(303, NetMsg.TYPE_ERROR).is_empty())

	server.sent.clear()
	manager.handle_client(202, NetMsg.make(NetMsg.TYPE_PING, {}))
	checks.check("ping is answered with a pong", not server.last_to(202, NetMsg.TYPE_PONG).is_empty())

	manager.handle_client(202, NetMsg.make(NetMsg.TYPE_LEAVE, {}))
	checks.check_eq("leave removes a member", room.member_count(), 1)
	checks.check("host stays when a guest leaves", room.snapshot.host_peer_id == 101)
	checks.check("the room announces who left", not server.last_broadcast(NetMsg.TYPE_PEER_LEFT).is_empty())

	manager.on_peer_disconnected(101)
	checks.check_eq("a room with nobody in it is reaped", manager.room_count(), 0)

	_reset_rooms()
	_create(401, "harbour_windows", "Ann")
	var second_code := String(manager.rooms.keys()[0])
	var second: Room = manager.rooms[second_code]
	_join(502, second_code, "Bo")
	_join(603, second_code, "Cee")

	manager.on_peer_disconnected(401)
	checks.check("host role hands over to a remaining player", second.snapshot.host_peer_id == 502, str(second.snapshot.host_peer_id))
	checks.check("the new host is told it hosts", second.snapshot.is_host(502))
	checks.check_eq("handover does not drop anyone else", second.member_count(), 2)

	# A phone whose socket vanished without a disconnect callback must still leave.
	(second.snapshot.members[502] as Dictionary)["last_seen"] = Time.get_unix_time_from_system() - 120.0
	manager._process(RoomManager.CLEANUP_INTERVAL_S + 1.0)
	checks.check_eq("a stale member is dropped on the next cleanup tick", second.member_count(), 1)
	checks.check("the room survives while someone is still present", manager.room_count() == 1)

	manager.on_peer_disconnected(603)
	checks.check_eq("the room goes when the last member goes", manager.room_count(), 0)


func _check_shared_state_fanout() -> void:
	_reset_rooms()
	_create(411, "harbour_windows", "Ann")
	var code := String(manager.rooms.keys()[0])
	var room: Room = manager.rooms[code]
	_join(512, code, "Bo")
	server.sent.clear()

	manager.handle_client(411, NetMsg.make(NetMsg.TYPE_GAME_STARTED, {
		"story_id": "harbour_windows",
		"story_state": {"step_id": "brief"},
		"progress": {"percent": 0.0},
	}))
	checks.check("game start reaches the other player", not server.last_broadcast(NetMsg.TYPE_GAME_STARTED).is_empty())
	checks.check_eq("room remembers which step the group is on", String(room.snapshot.story_state.get("step_id", "")), "brief")
	checks.check_eq("every member gets its own snapshot after a change", server.count_of(NetMsg.TYPE_ROOM_STATE), 2)

	# Only the host may publish a cursor (ADR-0015). The guest used to be allowed to do exactly this.
	manager.handle_client(411, NetMsg.make(NetMsg.TYPE_STEP_ADVANCED, {
		"story_id": "harbour_windows",
		"step_id": "walk_over",
		"by": 411,
		"progress": {"percent": 0.4},
		"story_state": {"step_id": "walk_over"},
	}))
	checks.check("the host moves the group forward", not server.last_broadcast(NetMsg.TYPE_STEP_ADVANCED).is_empty())
	checks.check_eq("the relay keeps the host's progress", float((room.snapshot.progress as Dictionary).get("percent", -1.0)), 0.4)
	checks.check_eq("the relay keeps the newest step", String(room.snapshot.story_state.get("step_id", "")), "walk_over")
	checks.check("relay events are not echoed back to their sender",
		int(server.last_broadcast(NetMsg.TYPE_STEP_ADVANCED).get("except", -1)) == 411)

	# A member may still report what it did - it simply cannot say where the group stands.
	manager.handle_client(512, NetMsg.make(NetMsg.TYPE_STEP_SOLVED, {
		"story_id": "harbour_windows",
		"step_id": "walk_over",
		"kind": "puzzle",
		"by": 512,
	}))
	checks.check("a member's fact reaches the room", not server.last_broadcast(NetMsg.TYPE_STEP_SOLVED).is_empty())
	checks.check_eq("a member's fact does not move the group's step",
		String(room.snapshot.story_state.get("step_id", "")), "walk_over")

	manager.handle_client(512, NetMsg.make(NetMsg.TYPE_GAME_STARTED, {"story_id": "some_other_story"}))
	checks.check("a story this room is not playing is refused", not _payload_to(512, NetMsg.TYPE_ERROR).is_empty())
	checks.check_eq("a refused event does not change the room", String(room.snapshot.story_state.get("step_id", "")), "walk_over")

	manager.handle_client(512, NetMsg.make(NetMsg.TYPE_ROOM_STATE, {}))
	checks.check("a client cannot ask the relay to broadcast a snapshot", not _payload_to(512, NetMsg.TYPE_ERROR).is_empty())

	server.sent.clear()
	_join(613, code, "Dee")
	var late := _payload_to(613, NetMsg.TYPE_ROOM_STATE)
	checks.check("a late joiner learns the story has started", bool(late.get("started", false)))
	checks.check_eq("a late joiner lands on the current step", String((late.get("story_state", {}) as Dictionary).get("step_id", "")), "walk_over")
	checks.check_eq("a late joiner sees the whole roster", (late.get("members", {}) as Dictionary).size(), 3)

	# The snapshot a client parses must keep the host flag for the right phone.
	var host_view := RoomSnapshot.from_payload(_payload_to(411, NetMsg.TYPE_ROOM_STATE))
	var guest_view := RoomSnapshot.from_payload(_payload_to(512, NetMsg.TYPE_ROOM_STATE))
	checks.check("the host's own snapshot says it hosts", host_view.i_am_host())
	checks.check("a guest's snapshot does not", not guest_view.i_am_host())


## Who may move the group (ADR-0015). The relay is still dumb about answers - it only decides whose
## cursor it carries, and it says so in a sentence the app can show.
func _check_progress_ownership() -> void:
	_reset_rooms()
	_create(1001, "harbour_windows", "Ann")
	var code := String(manager.rooms.keys()[0])
	var room: Room = manager.rooms[code]
	_join(1002, code, "Bo")
	_join(1003, code, "Cee")

	# Starting the group is a cursor event too, so a member cannot do it.
	manager.handle_client(1003, NetMsg.make(NetMsg.TYPE_GAME_STARTED, {
		"story_id": "harbour_windows",
		"story_state": {"step_id": "brief"},
	}))
	var start_refusal := String(_payload_to(1003, NetMsg.TYPE_ERROR).get("message", ""))
	checks.check("a member cannot start the group", start_refusal.contains("only the host"), start_refusal)
	checks.check("a member's attempt to start does not start the room", not room.snapshot.started,
		room.snapshot.describe())
	checks.check("...and nobody else is told a story started", server.last_broadcast(NetMsg.TYPE_GAME_STARTED).is_empty())

	# The host can, and that is the state a member's cursor is then measured against.
	manager.handle_client(1001, NetMsg.make(NetMsg.TYPE_GAME_STARTED, {
		"story_id": "harbour_windows",
		"story_state": {"step_id": "brief"},
		"progress": {"percent": 0.0},
	}))
	checks.check("the host starts the room", room.snapshot.started, room.snapshot.describe())
	server.sent.clear()

	# A member's cursor is refused, and the room is left exactly as it was.
	manager.handle_client(1002, NetMsg.make(NetMsg.TYPE_STEP_ADVANCED, {
		"story_id": "harbour_windows",
		"step_id": "somewhere_else",
		"progress": {"percent": 0.9},
		"story_state": {"step_id": "somewhere_else"},
	}))
	var refusal := String(_payload_to(1002, NetMsg.TYPE_ERROR).get("message", ""))
	checks.check("a member cannot move the group", refusal.contains("only the host"), refusal)
	checks.check("the refusal goes to the member that tried, not to the room",
		server.last_broadcast(NetMsg.TYPE_STEP_ADVANCED).is_empty())
	checks.check_eq("a refused cursor does not change the group's step",
		String(room.snapshot.story_state.get("step_id", "")), "brief")
	checks.check_eq("a refused cursor does not change the group's progress",
		float((room.snapshot.progress as Dictionary).get("percent", -1.0)), 0.0)

	# Everything a member did is still worth telling the room.
	for fact: String in [NetMsg.TYPE_STEP_SOLVED, NetMsg.TYPE_STEP_FAILED, NetMsg.TYPE_HINT_USED,
			NetMsg.TYPE_FALLBACK_CONFIRMED, NetMsg.TYPE_ADVANCE_REQUEST]:
		server.sent.clear()
		manager.handle_client(1002, NetMsg.make(fact, {
			"story_id": "harbour_windows",
			"step_id": "brief",
			"kind": "puzzle",
			"by": 1002,
			"tries": 1,
		}))
		checks.check("a member may publish %s" % fact, not server.last_broadcast(fact).is_empty())

	# A member that cannot load the room's story is visible to the host, in one bounded line.
	server.sent.clear()
	manager.handle_client(1002, NetMsg.make(NetMsg.TYPE_STORY_UNAVAILABLE, {
		"story_id": "harbour_windows",
		"reason": "story needs app version 9.9.9; this app is 0.2.0\n%s" % "detail ".repeat(80),
		"by": 1002,
	}))
	var announced := _payload_broadcast(NetMsg.TYPE_STORY_UNAVAILABLE)
	checks.check("a member's refusal to load the story reaches the room", not announced.is_empty())
	checks.check_eq("the room is told who refused", int(announced.get("by", 0)), 1002)
	var announced_reason := String(announced.get("reason", ""))
	checks.check("the announced reason is one bounded line",
		announced_reason.length() <= NetMsg.MAX_REASON_LENGTH and not announced_reason.contains("\n"),
		announced_reason)

	# And it stays visible: a feed line scrolls away, a member list does not, so the host can still see
	# which phones are stuck (ADR-0015, OI-30).
	checks.check("the refusing member is marked in the room", room.snapshot.is_refused(1002),
		room.snapshot.describe())
	var marked := _payload_to(1001, NetMsg.TYPE_ROOM_STATE)
	var wire_members: Dictionary = marked.get("members", {}) as Dictionary
	var marked_entry: Dictionary = wire_members.get("1002", {}) as Dictionary
	checks.check("every other phone is told who cannot play",
		not (marked_entry.get("refused", {}) as Dictionary).is_empty(), JSON.stringify(marked_entry))
	checks.check("...and the reason is bounded before it is stored",
		room.snapshot.refusal_reason(1002).length() <= NetMsg.MAX_REASON_LENGTH,
		room.snapshot.refusal_reason(1002))
	checks.check_eq("...and every phone gets the same reason as the room holds",
		String((marked_entry.get("refused", {}) as Dictionary).get("reason", "")),
		room.snapshot.refusal_reason(1002))
	checks.check("a member that can play is not marked", not room.snapshot.is_refused(1003),
		room.snapshot.describe())

	manager.handle_client(1002, NetMsg.make(NetMsg.TYPE_HINT_USED, {
		"story_id": "harbour_windows", "step_id": "brief", "kind": "puzzle", "by": 1002,
	}))
	checks.check("the mark goes away when that member publishes something it can do",
		not room.snapshot.is_refused(1002), JSON.stringify(wire_members.get("1002", {})))

	# The handshake half: an app that does not speak cursor ownership never gets into the room.
	_reset_rooms()
	_create(1101, "harbour_windows", "Ann")
	var handshake_code := String(manager.rooms.keys()[0])
	server.sent.clear()
	manager.handle_client(1102, NetMsg.make(NetMsg.TYPE_JOIN, {"code": handshake_code, "name": "Old"}))
	var old_join := String(_payload_to(1102, NetMsg.TYPE_ERROR).get("message", ""))
	checks.check("an app that announced no group protocol is refused at the door",
		old_join.contains("group protocol"), old_join)
	manager.handle_client(1103, NetMsg.make(NetMsg.TYPE_JOIN, {
		"code": handshake_code,
		"name": "Older",
		NetMsg.FIELD_GROUP_PROTOCOL: 1,
	}))
	var older_join := String(_payload_to(1103, NetMsg.TYPE_ERROR).get("message", ""))
	checks.check("an app that announced an older group protocol is refused",
		older_join.contains("group protocol"), older_join)
	checks.check("creating a room needs the same handshake", manager.room_count() == 1)
	manager.handle_client(1104, NetMsg.make(NetMsg.TYPE_CREATE, {"story_id": "harbour_windows", "name": "Old"}))
	var old_create := String(_payload_to(1104, NetMsg.TYPE_ERROR).get("message", ""))
	checks.check("an old app cannot open a room either", old_create.contains("group protocol"), old_create)
	checks.check_eq("a refused handshake adds nobody to the room",
		manager.find_room(handshake_code).member_count(), 1)


## A cursor payload as the host publishes it.
func _cursor(step_id: String) -> Dictionary:
	return {
		"story_id": "harbour_windows",
		"step_id": step_id,
		"progress": {step_id: {"status": "active"}},
		"story_state": {"story_id": "harbour_windows", "step_id": step_id, "completed_steps": []},
	}


## The cost of one writer, and what the relay does about it (ADR-0015): a host that is connected but
## stopped answering leaves a room that cannot move, because nobody else may write the cursor. So a
## request that goes unanswered hands the room to the member that made it - that member is the one
## proved to want to play. `sweep_rooms` is run directly and the window is shortened, so this is a check
## about the rule rather than about waiting.
func _check_host_stall() -> void:
	_reset_rooms()
	_create(1401, "harbour_windows", "Ann")
	var code := String(manager.rooms.keys()[0])
	var room: Room = manager.rooms[code]
	_join(1402, code, "Bo")
	_join(1403, code, "Cee")
	manager.handle_client(1401, NetMsg.make(NetMsg.TYPE_GAME_STARTED, _cursor("brief")))

	manager.handle_client(1402, NetMsg.make(NetMsg.TYPE_ADVANCE_REQUEST, {
		"story_id": "harbour_windows", "step_id": "brief", "kind": "puzzle", "by": 1402,
	}))
	checks.check("a request to move on is held against the host",
		room.pending_requester() == 1402 and room.request_age() >= 0.0,
		"requester %d, age %.3f" % [room.pending_requester(), room.request_age()])
	checks.check_eq("asking does not depose a host on its own", room.snapshot.host_peer_id, 1401)

	manager.handle_client(1401, NetMsg.make(NetMsg.TYPE_STEP_ADVANCED, _cursor("lookout")))
	checks.check("a cursor from the host answers the request", room.request_age() < 0.0,
		"age %.3f" % room.request_age())

	# Now the host is connected and silent, which is the one way a room can stall.
	manager.handle_client(1402, NetMsg.make(NetMsg.TYPE_ADVANCE_REQUEST, {
		"story_id": "harbour_windows", "step_id": "lookout", "kind": "puzzle", "by": 1402,
	}))
	manager.host_response_seconds = 0.0
	manager.sweep_rooms()
	checks.check_eq("a host that will not answer loses the right to move the group",
		room.snapshot.host_peer_id, 1402)
	checks.check_eq("the room says why the host changed",
		room.snapshot.host_change_reason, RoomSnapshot.CHANGE_STALLED)
	var told := _payload_to(1403, NetMsg.TYPE_ROOM_STATE)
	checks.check_eq("every phone is told who moves the group now", int(told.get("host_peer_id", 0)), 1402)
	checks.check_eq("and every phone is told why",
		String(told.get("host_change_reason", "")), RoomSnapshot.CHANGE_STALLED)

	manager.handle_client(1402, NetMsg.make(NetMsg.TYPE_STEP_ADVANCED, _cursor("ledger")))
	var moved := _payload_broadcast(NetMsg.TYPE_STEP_ADVANCED)
	checks.check_eq("the promoted member can move the group", String(moved.get("step_id", "")), "ledger")
	checks.check_eq("and the room's own state follows the new host",
		String(room.snapshot.story_state.get("step_id", "")), "ledger")

	server.sent.clear()
	manager.handle_client(1401, NetMsg.make(NetMsg.TYPE_STEP_ADVANCED, _cursor("harbour")))
	var refused := String(_payload_to(1401, NetMsg.TYPE_ERROR).get("message", ""))
	checks.check("the old host is refused, with the reason it already had",
		refused.contains("only the host"), refused)

	# And the room is left alone afterwards: a phone that comes back must not win the role straight
	# back and start a tug of war over the cursor.
	manager.handle_client(1403, NetMsg.make(NetMsg.TYPE_ADVANCE_REQUEST, {
		"story_id": "harbour_windows", "step_id": "ledger", "kind": "puzzle", "by": 1403,
	}))
	manager.sweep_rooms()
	checks.check_eq("a handover is not undone straight away", room.snapshot.host_peer_id, 1402)

	# The rule only matters if the relay's own timer runs the pass, so a second room is handed over by
	# `_process` rather than by this check calling `sweep_rooms()` itself.
	_reset_rooms()
	_create(1501, "harbour_windows", "Ann")
	var timer_code := String(manager.rooms.keys()[0])
	var timer_room: Room = manager.rooms[timer_code]
	_join(1502, timer_code, "Bo")
	manager.handle_client(1501, NetMsg.make(NetMsg.TYPE_GAME_STARTED, _cursor("brief")))
	manager.handle_client(1502, NetMsg.make(NetMsg.TYPE_ADVANCE_REQUEST, {
		"story_id": "harbour_windows", "step_id": "brief", "kind": "puzzle", "by": 1502,
	}))
	checks.check_eq("a room is not handed over between sweeps either",
		timer_room.snapshot.host_peer_id, 1501)
	manager.cleanup_interval_seconds = 0.0
	# Two frames: the first is where the await resumes, the second is where the manager's `_process`
	# gets its delta and runs the pass.
	await get_tree().process_frame
	await get_tree().process_frame
	checks.check_eq("the relay's own timer hands the room over", timer_room.snapshot.host_peer_id, 1502)
	checks.check_eq("and says why on the wire",
		String(timer_room.snapshot.host_change_reason), RoomSnapshot.CHANGE_STALLED)
	manager.cleanup_interval_seconds = RoomManager.CLEANUP_INTERVAL_S
	manager.host_response_seconds = RoomManager.HOST_RESPONSE_SECONDS


## What a full room costs the relay, because ADR-0015 funnels every cursor through one peer. The
## numbers are printed so the guard's constants are a decision with evidence behind them, and checked
## so a change that multiplies the host's publishes fails here instead of on a phone.
func _check_burst() -> void:
	_reset_rooms()
	_create(1201, "harbour_windows", "Ann")
	var code := String(manager.rooms.keys()[0])

	# A real cursor from the real story, so the byte count is a measurement and not a guess.
	var loaded := StoryLoader.load_bundled("harbour_windows", "en", AppVersion.current())
	if not bool(loaded["ok"]):
		checks.check("the burst check needs a bundled story to measure", false,
			"; ".join(loaded["errors"] as PackedStringArray))
		return
	var runtime := StoryRuntime.new(loaded["story"] as Story)
	runtime.start()
	var cursor_payload := NetMsg.sanitize(NetMsg.TYPE_STEP_ADVANCED, {
		"story_id": "harbour_windows",
		"step_id": runtime.current_step_id,
		"by": 1201,
		"progress": runtime.progress(),
		"story_state": runtime.state_dict(),
	})
	var cursor_bytes := NetMsg.encode(NetMsg.make(NetMsg.TYPE_STEP_ADVANCED, cursor_payload)).size()

	var members: Array[int] = []
	for index in range(1, manager.guard.MAX_MEMBERS_PER_ROOM):
		var peer_id := 1201 + index
		_join(peer_id, code, "Player %d" % index)
		members.append(peer_id)
	manager.handle_client(1201, NetMsg.make(NetMsg.TYPE_GAME_STARTED, {
		"story_id": "harbour_windows",
		"story_state": {"step_id": runtime.current_step_id},
		"progress": runtime.progress(),
	}))
	server.sent.clear()

	# The worst realistic moment: the whole room solves the same clue in one window.
	for peer_id: int in members:
		manager.handle_client(peer_id, NetMsg.make(NetMsg.TYPE_STEP_SOLVED, {
			"story_id": "harbour_windows",
			"step_id": runtime.current_step_id,
			"kind": "puzzle",
			"by": peer_id,
		}))
	var fact_count := server.count_of(NetMsg.TYPE_STEP_SOLVED)

	# ...and what Session then makes the host publish: one cursor per accepted fact.
	for index in fact_count:
		manager.handle_client(1201, NetMsg.make(NetMsg.TYPE_STEP_ADVANCED, cursor_payload))
	var cursor_count := server.count_of(NetMsg.TYPE_STEP_ADVANCED)

	print("note  [relay] burst: %d members solving the same clue at once -> %d member facts, %d host cursors" % [
		members.size(), fact_count, cursor_count,
	])
	print("note  [relay] one cursor is %d bytes against a %d byte message limit" % [cursor_bytes, NetMsg.MAX_MESSAGE_BYTES])
	print("note  [relay] the guard allows %d messages per %ds per peer" % [
		manager.guard.MESSAGES_PER_WINDOW, int(manager.guard.WINDOW_SECONDS),
	])

	checks.check_eq("every member fact is relayed", fact_count, members.size())
	checks.check_eq("one fact costs the host exactly one cursor", cursor_count, members.size())
	checks.check("a full room solving at once stays inside the host's message budget",
		cursor_count <= manager.guard.MESSAGES_PER_WINDOW,
		"%d host cursors against a %d limit" % [cursor_count, manager.guard.MESSAGES_PER_WINDOW])
	checks.check("the host still has room for its own answers and pings",
		manager.guard.allow_message(1201).is_empty(), "the host spent its window")
	checks.check("a realistic cursor fits the message size limit with room to spare",
		cursor_bytes * 4 < NetMsg.MAX_MESSAGE_BYTES,
		"%d bytes against %d" % [cursor_bytes, NetMsg.MAX_MESSAGE_BYTES])


func _check_guards() -> void:
	var allowed := 0
	var blocked := 0
	for i in 30:
		if manager.guard.allow_message(901).is_empty():
			allowed += 1
		else:
			blocked += 1
	checks.check_eq("a normal burst of traffic is allowed through", allowed, manager.guard.MESSAGES_PER_WINDOW)
	checks.check("a flooding client is stopped", blocked > 0)

	# The same limit has to be reachable through the real entry point, not just the guard.
	_reset_rooms()
	for i in 30:
		_join(902, "QQQQQQ", "Flood")
	var last_reason := String(_payload_to(902, NetMsg.TYPE_ERROR).get("message", ""))
	checks.check("a flooding client is refused at the door", last_reason.contains("rate limit"), last_reason)

	checks.check_eq("names are truncated to something a phone can show",
		manager.guard.clean_name("x".repeat(80)).length(), manager.guard.MAX_NAME_LENGTH)
	checks.check("an empty name still gets something safe to display", manager.guard.clean_name("   ") == "player")
	checks.check("characters that would break the JSON are removed",
		not manager.guard.clean_name("a\"b\\c").contains("\""))
	checks.check("room cap is enforced", not manager.guard.allow_new_room(manager.guard.MAX_ROOMS).is_empty())
	checks.check("member cap is enforced", not manager.guard.allow_join(manager.guard.MAX_MEMBERS_PER_ROOM).is_empty())

	_reset_rooms()
	_create(700, "harbour_windows", "Ann")
	var code := String(manager.rooms.keys()[0])
	for peer in range(701, 700 + manager.guard.MAX_MEMBERS_PER_ROOM):
		_join(peer, code, "Player %d" % peer)
	var room: Room = manager.rooms[code]
	checks.check_eq("a room fills to the member cap", room.member_count(), manager.guard.MAX_MEMBERS_PER_ROOM)
	_join(899, code, "Late")
	checks.check_eq("a full room refuses another player", room.member_count(), manager.guard.MAX_MEMBERS_PER_ROOM)
	checks.check("the refused player is told why", not _payload_to(899, NetMsg.TYPE_ERROR).is_empty())
	checks.check("the refused player is not silently added to the room", manager.room_for(899) == null)


func _check_snapshot_payload() -> void:
	_reset_rooms()
	_create(801, "harbour_windows", "Ann")
	var code := String(manager.rooms.keys()[0])
	var room: Room = manager.rooms[code]
	_join(802, code, "Bo")
	room.touch(802)

	var payload := room.snapshot.payload(802)
	checks.check_eq("payload carries the peer's own id", int(payload.get("you", 0)), 802)
	checks.check_eq("payload carries the host id", int(payload.get("host_peer_id", 0)), 801)
	checks.check_eq("payload carries the room code", String(payload.get("code", "")), code)
	checks.check("peer ids are strings on the wire", (payload.get("members", {}) as Dictionary).has("802"))
	checks.check("a shared payload does not claim an id", not room.snapshot.payload().has("you"))

	var parsed := RoomSnapshot.from_payload(JSON.parse_string(JSON.stringify(payload)))
	checks.check_eq("snapshot survives a JSON round trip", parsed.my_id, 802)
	checks.check_eq("snapshot keeps the host", parsed.host_peer_id, 801)
	checks.check_eq("snapshot keeps every member", parsed.member_count(), 2)
	checks.check_eq("snapshot keeps the story", parsed.story_id, "harbour_windows")
	checks.check("a guest snapshot does not claim the host role", not parsed.i_am_host())
	checks.check("a host snapshot does", room.snapshot.payload(801) != {} and RoomSnapshot.from_payload(room.snapshot.payload(801)).i_am_host())
	checks.check_eq("member names come back sorted for the lobby row", parsed.names()[0], "Ann")
	checks.check("a fresh member is not stale", parsed.stale_peers(30.0).is_empty())
	checks.check("the room describes itself for logs", parsed.describe().contains(RoomCode.for_display(code)), parsed.describe())

	var damaged := RoomSnapshot.from_payload({"members": {"not-a-number": {"name": "x"}}})
	checks.check_eq("a corrupt member key is skipped instead of crashing", damaged.member_count(), 0)


func _check_relay_stores_no_answers() -> void:
	_reset_rooms()
	var direct := NetMsg.sanitize(NetMsg.TYPE_STEP_SOLVED, {
		"story_id": "harbour_windows",
		"step_id": "windows",
		"kind": "solved",
		"answer": 9,
		"solution": "count the windows",
		"verify": {"expected": 9},
		"story_state": {"step_id": "windows", "passcode": "lygten", "chapter": 1},
	})
	checks.check_eq("documented keys survive sanitising", String(direct.get("step_id", "")), "windows")
	checks.check("an answer never survives sanitising", not direct.has("answer"))
	checks.check("a solution never survives sanitising", not direct.has("solution"))
	checks.check("a verify block never survives sanitising", not direct.has("verify"))
	checks.check("keys outside the protocol are dropped", not direct.has("nested"))
	# A fact carries no cursor at all (ADR-0015), so there is no nested story_state left to hide an
	# answer in - the smuggling route is gone rather than merely filtered.
	checks.check("a fact payload gets no story_state to smuggle through", not direct.has("story_state"))

	var cursor := NetMsg.sanitize(NetMsg.TYPE_STEP_ADVANCED, {
		"story_id": "harbour_windows",
		"step_id": "windows",
		"story_state": {"step_id": "windows", "passcode": "lygten", "chapter": 1},
	})
	checks.check("sensitive keys are stripped at any depth", not (cursor.get("story_state", {}) as Dictionary).has("passcode"))
	checks.check("harmless nested keys are kept", (cursor.get("story_state", {}) as Dictionary).has("chapter"))
	checks.check("an undocumented type relays nothing", NetMsg.sanitize(NetMsg.TYPE_ROOM_STATE, {"anything": 1}).is_empty())

	_create(421, "harbour_windows", "Ann")
	var code := String(manager.rooms.keys()[0])
	var room: Room = manager.rooms[code]
	_join(522, code, "Bo")
	server.sent.clear()

	manager.handle_client(522, NetMsg.make(NetMsg.TYPE_STEP_FAILED, {
		"story_id": "harbour_windows",
		"step_id": "windows",
		"kind": "wrong_answer",
		"tries": 2,
		"by": 522,
		"answer": 9,
	}))
	var relayed := _payload_broadcast(NetMsg.TYPE_STEP_FAILED)
	checks.check_eq("step events keep the step id", String(relayed.get("step_id", "")), "windows")
	checks.check_eq("step events keep how many tries it took", int(relayed.get("tries", 0)), 2)
	checks.check_eq("step events keep who did it", int(relayed.get("by", 0)), 522)
	checks.check("the answer is not relayed to the rest of the room", not relayed.has("answer"))
	checks.check("the relay keeps no answer state either", not room.snapshot.story_state.has("answer"))

	# Only the host can publish a cursor, so this is the host trying to smuggle an answer inside one.
	manager.handle_client(421, NetMsg.make(NetMsg.TYPE_STEP_ADVANCED, {
		"story_id": "harbour_windows",
		"step_id": "code_word",
		"by": 421,
		"story_state": {"step_id": "code_word", "answer": "lygten"},
		"progress": {"percent": 0.8},
	}))
	checks.check("an answer smuggled inside story_state is dropped", not room.snapshot.story_state.has("answer"))
	checks.check_eq("the step itself still reaches the room", String(room.snapshot.story_state.get("step_id", "")), "code_word")


## The schedule a phone follows when its relay disappears (OI-07), and the line the whole feature rests
## on: a player who left a room is not a player whose connection died. No sockets here - `tools/net_smoke.sh`
## The monitoring endpoint (docs/ops/monitoring.md): client_error messages are counted and never
## become fan-out traffic, and the HTTP surface serves them read-only. The HTTP part is answered
## through _handle_request directly, so these checks keep the suite's "no sockets" rule.
func _check_monitor_endpoint() -> void:
	_reset_rooms()
	manager.client_error_total = 0
	manager.client_error_counts.clear()
	manager.recent_client_errors.clear()
	_create(2001, "harbour_windows", "Ann")
	var code := String(manager.rooms.keys()[0])
	_join(2002, code, "Bob")

	manager.handle_client(2002, NetMsg.make(NetMsg.TYPE_CLIENT_ERROR, {
		"message": "GPS fix lost",
		"context": "location",
		"stage": "fix",
		"version": AppVersion.current(),
	}))
	var payload: Dictionary = manager.monitor_payload()
	var errors: Dictionary = payload["client_errors"]
	checks.check_eq("a member's client_error is counted", int(errors["total"]), 1)
	checks.check_eq("...and grouped by context/stage", int(errors["by_context_stage"].get("location/fix", 0)), 1)
	checks.check_eq("...and attributed to the room it came from",
		int((payload["rooms"][0] as Dictionary)["client_errors"]), 1)
	checks.check_eq("...the relay remembers the message it was given",
		String((errors["recent"][0] as Dictionary)["message"]), "GPS fix lost")
	checks.check_eq("client errors are diagnostics, never fan-out",
		server.count_of(NetMsg.TYPE_CLIENT_ERROR), 0)

	# A peer outside any room is still counted relay-wide: a phone that has not joined yet can
	# see something worth counting.
	manager.handle_client(3001, NetMsg.make(NetMsg.TYPE_CLIENT_ERROR, {
		"message": "late joiner saw this",
		"context": "session",
		"stage": "join",
		"version": "0",
	}))
	checks.check_eq("an error from a peer with no room is still counted relay-wide",
		int(manager.monitor_payload()["client_errors"]["total"]), 2)
	checks.check_eq("...but attributed to no room", manager.rooms[code].client_errors, 1)

	var monitor := MonitorHttpServer.new()
	monitor.manager = manager
	var ok_text := monitor._handle_request("GET /games.json HTTP/1.1\r\nHost: relay\r\n\r\n").get_string_from_utf8()
	checks.check("the monitoring endpoint serves live games as JSON",
		ok_text.begins_with("HTTP/1.0 200 OK"), ok_text.left(80))
	var served: Variant = JSON.parse_string(ok_text.get_slice("\r\n\r\n", 1))
	checks.check("...and the JSON lists the live room",
		served is Array and (served as Array).size() == 1, ok_text.left(120))

	monitor.token = "secret"
	var refused := monitor._handle_request("GET /games.json HTTP/1.1\r\nHost: relay\r\n\r\n")
	checks.check("with a token set, an unauthenticated request is refused",
		refused.get_string_from_utf8().begins_with("HTTP/1.0 401"), "")
	var allowed := monitor._handle_request("GET /games.json HTTP/1.1\r\nHost: relay\r\nAuthorization: Bearer secret\r\n\r\n")
	checks.check("...and the right bearer token is accepted",
		allowed.get_string_from_utf8().begins_with("HTTP/1.0 200 OK"), "")
	var wrong := monitor._handle_request("GET /games.json HTTP/1.1\r\nHost: relay\r\nAuthorization: Bearer wrong\r\n\r\n")
	checks.check("...and a wrong one is not", wrong.get_string_from_utf8().begins_with("HTTP/1.0 401"), "")
	var page := monitor._handle_request("GET / HTTP/1.1\r\nHost: relay\r\nAuthorization: Bearer secret\r\n\r\n")
	checks.check("the dashboard page names the live room",
		page.get_string_from_utf8().contains(code), "")
	var missing := monitor._handle_request("GET /nope HTTP/1.1\r\nHost: relay\r\nAuthorization: Bearer secret\r\n\r\n")
	checks.check("an unknown path is a 404, not a crash",
		missing.get_string_from_utf8().begins_with("HTTP/1.0 404"), "")
	monitor.free()


## The verbose debug pipeline (net/debug/debug_logger.gd): debug_click/debug_log are counted and
## buffered for the monitor's /debug.json, and never become fan-out traffic - the same posture as
## client_error.
func _check_debug_pipeline() -> void:
	_reset_rooms()
	manager.debug_click_total = 0
	manager.debug_log_total = 0
	manager.debug_events.clear()
	_create(4001, "harbour_windows", "Ann")
	_join(4002, String(manager.rooms.keys()[0]), "Bob")

	manager.handle_client(4002, NetMsg.make(NetMsg.TYPE_DEBUG_CLICK, {
		"name": "hint_button",
		"path": "/story",
		"version": AppVersion.current(),
		"bogus": "must not survive the whitelist",
	}))
	manager.handle_client(4002, NetMsg.make(NetMsg.TYPE_DEBUG_LOG, {
		"level": 3,
		"message": "GPS fix lost",
		"context": "location",
		"version": "0",
	}))
	var debug: Dictionary = manager.monitor_payload()["debug"]
	checks.check_eq("a member's debug click is counted", int(debug["click_total"]), 1)
	checks.check_eq("a member's debug log line is counted", int(debug["log_total"]), 1)
	var recent: Array = debug["recent"]
	checks.check_eq("the ring buffer holds both events", recent.size(), 2)
	checks.check("the payload whitelist strips unknown keys",
		not (recent[0]["payload"] as Dictionary).has("bogus"))
	checks.check("debug events are diagnostics, never fan-out",
		server.count_of(NetMsg.TYPE_DEBUG_CLICK) + server.count_of(NetMsg.TYPE_DEBUG_LOG) == 0)

	# A peer with no room still has its debug events counted relay-wide, like client_error.
	manager.handle_client(5001, NetMsg.make(NetMsg.TYPE_DEBUG_LOG, {
		"level": 1,
		"message": "late joiner saw this",
		"context": "session",
		"version": "0",
	}))
	checks.check_eq("an event from a peer with no room is still counted relay-wide",
		int(manager.monitor_payload()["debug"]["log_total"]), 2)

	# The ring buffer is bounded: flooding it past the cap keeps only the newest events.
	for index in range(RoomManager.MAX_DEBUG_EVENTS + 50):
		manager._handle_debug_event(4002, NetMsg.TYPE_DEBUG_LOG, {
			"level": 0,
			"message": "spam %d" % index,
			"context": "",
			"version": "0",
		})
	checks.check_eq("the debug ring buffer is bounded",
		manager.debug_events.size(), RoomManager.MAX_DEBUG_EVENTS)

	var monitor := MonitorHttpServer.new()
	monitor.manager = manager
	var debug_text := monitor._handle_request("GET /debug.json HTTP/1.1\r\nHost: relay\r\n\r\n").get_string_from_utf8()
	checks.check("the monitor serves the debug buffer as JSON",
		debug_text.begins_with("HTTP/1.0 200 OK"), debug_text.left(80))
	monitor.token = "secret"
	var refused := monitor._handle_request("GET /debug.json HTTP/1.1\r\nHost: relay\r\n\r\n")
	checks.check("with a token set, /debug.json is refused unauthenticated",
		refused.get_string_from_utf8().begins_with("HTTP/1.0 401"), "")
	monitor.free()

	# Regression guard for the client half of the pipeline: press capture is the DebugLogger
	# autoload's `_input` override, and a virtual method that is removed or renamed fails
	# silently - presses just stop being captured - so assert the hook and its behaviour here.
	checks.check("the debug logger overrides _input to capture presses",
		DebugLogger.has_method("_input"))
	var was_enabled := DebugLogger.enabled
	DebugLogger.enabled = true
	var press := InputEventMouseButton.new()
	press.pressed = true
	DebugLogger._input(press)
	checks.check("a press raises the pending capture flag", DebugLogger._pending_press)
	DebugLogger._pending_press = false
	DebugLogger.enabled = was_enabled


## scenario 2 and 3 are where the transport itself is proven over a real WebSocket.
func _check_reconnect_policy() -> void:
	var policy := ReconnectPolicy.new()
	var first: Dictionary = policy.decide(true, "relay connection lost")
	checks.check("a lost relay is dialled again instead of ending the game", bool(first["retry"]), JSON.stringify(first))
	checks.check_eq("the first retry waits one second", float(first["wait"]), 1.0)
	checks.check_eq("...counted as the first of six", int(first["attempt"]), 1)

	var waits: Array[float] = [float(first["wait"])]
	for _extra: int in range(ReconnectPolicy.RETRY_WAITS_SECONDS.size() - 1):
		waits.append(float(policy.decide(true, "relay connection lost")["wait"]))
	var growing := true
	for index: int in range(1, waits.size()):
		if waits[index] < waits[index - 1]:
			growing = false
	checks.check("the waits grow instead of hammering a relay that is down", growing, str(waits))
	checks.check_eq("six retries spend 47 seconds", policy.spent_seconds(), 47.0)
	checks.check("the whole budget fits inside the relay's own room lifetime",
		policy.spent_seconds() <= RoomManager.ROOM_IDLE_TIMEOUT_S,
		"%.0f s against %.0f s" % [policy.spent_seconds(), RoomManager.ROOM_IDLE_TIMEOUT_S])

	var last: Dictionary = policy.decide(true, "relay connection lost")
	checks.check("the seventh attempt is refused instead of dialling forever", not bool(last["retry"]), JSON.stringify(last))
	checks.check("giving up says how many tries it took and for how long",
		String(last["text"]).contains("6 attempts") and String(last["text"]).contains("47 s"), String(last["text"]))
	checks.check("...and still names the loss that started it",
		String(last["text"]).contains("relay connection lost"), String(last["text"]))
	checks.check_eq("a spent policy is empty again for the next request", policy.retries_used, 0)

	var left: Dictionary = ReconnectPolicy.new().decide(false, "closed by client")
	checks.check("a deliberate leave is never dialled back", not bool(left["retry"]), JSON.stringify(left))
	checks.check_eq("...and the reason a screen is given is the one it was given", String(left["text"]), "closed by client")

	# `Net` carries that difference as `keep_room_alive`: set when SessionClient asks for a room, cleared
	# when the player leaves one.
	Net.want_room(true)
	checks.check("wanting a room is what makes a lost socket worth dialling again", Net.keep_room_alive, str(Net.keep_room_alive))
	Net.want_room(false)
	checks.check("leaving a room empties the retry budget",
		Net.policy.retries_used == 0 and not Net.is_reconnecting(), Net.policy.describe())
