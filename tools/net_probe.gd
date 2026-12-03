extends Node
## Live relay probe: drives the app's own Session layer against a real relay process.
##
##   godot --headless --path . res://tools/net_probe.tscn -- --role host --server ws://127.0.0.1:9411
##   godot --headless --path . res://tools/net_probe.tscn -- --role guest --server ws://127.0.0.1:9411
##   godot --headless --path . res://tools/net_probe.tscn -- --role survivor --server ws://127.0.0.1:9411
##   godot --headless --path . res://tools/net_probe.tscn -- --role blip --server ws://127.0.0.1:9411
##   godot --headless --path . res://tools/net_probe.tscn -- --role joiner --server ws://127.0.0.1:9411
##
## Run them together (with the relay) using tools/net_smoke.sh. Exit code 0 means the whole group-play
## round trip worked over a real WebSocket: room created, second phone joined, the host announced the
## start, the guest was refused when it tried to move the group, and the host's cursor arrived at the
## guest (ADR-0015).
##
## The relay is killed under the `survivor` and a fresh one is started: it must notice the loss, keep
## dialling, ask for the room code it remembers, take the refusal when that room turns out to be gone, and
## host the same story again - **on the step it had reached**, not at the beginning (OI-07, ADR-0017,
## OI-32). To make that provable the survivor starts the story and walks two narrative steps before the
## relay goes, writes the step it reached into `user://net_probe_step.txt` for the `joiner` to compare
## against, and re-joins the joiner onto that step. With `-- --drop-runtime` it also leaves play first, so
## what has to rebuild the room is the save on disk rather than a live runtime - the case a phone that
## restarted has.
##
## `blip` also presses what the problem screen offers a phone that gave up on its room (OI-31): a `join`
## for the room it remembers. The relay still has this peer in that room, so it answers by handing the
## room back, and what the probe checks is that pressing it leaves the phone in the same room instead of
## hanging it or splitting the group in two.
##
## It deliberately reuses the Session autoload instead of building its own SessionClient:
## one process must have exactly one client on the shared relay connection.

const STORY_ID := "harbour_windows"
const CODE_FILE := "user://net_probe_code.txt"
## The step the survivor had reached, so the joiner can assert it landed on the same one (OI-32).
const STEP_FILE := "user://net_probe_step.txt"
const TIMEOUT_SECONDS := 25.0
## The survivor waits through a relay restart and the retry schedule behind it (1+2+4+8+16+16 s).
const SURVIVOR_TIMEOUT_SECONDS := 70.0
## The joiner polls the code file, which the survivor rewrites once its new room exists.
const JOIN_TRY_SECONDS := 2.0
## How far into the story the survivor walks before the relay is killed. Two narrative steps is enough to
## be a step other than the first one, which is the whole difference OI-32 is about.
const STEPS_TO_REACH := 2

## The sentence RoomManager answers a non-host cursor with (ADR-0015), matched by substring so the
## probe does not depend on the protocol number inside it.
const REFUSAL_TEXT := "only the host moves the group"
## The sentence RoomManager answers a remembered-but-gone room code with (OI-07).
const ROOM_GONE_TEXT := "no room with code"

## How long the host lingers after answering a request, so the cursor it published has actually left
## the socket before the process quits.
const FLUSH_SECONDS := 1.5

var role := "host"
var elapsed := 0.0
var finished := false
var join_attempted := false
var announced := false
var cursor_attempted := false
var requested := false

## When the host saw the guest's request to move, so it can let its own cursor leave the socket.
var requested_at := -1.0

var saw_two_members := false
var saw_game_started := false
var saw_step_event := false
var saw_cursor_refusal := false
var saw_advance_request := false
var failures: PackedStringArray = []

## Survivor (OI-07): what the client did when the relay died under it.
var saw_reconnecting := false
var saw_retried_dial := false
var saw_room_gone := false
var saw_rejoined := false
var renewed_kind := ""
## Survivor (OI-32): how far it got before the relay went, and what the re-hosted room came back to.
var played := false
var advances_tried := 0
var reached_step := ""
var saw_resumed_step := false
var saw_room_started_again := false
## `-- --drop-runtime`: leave play before the relay goes, so the re-hosted room has to be rebuilt from the
## save on disk rather than from a runtime that happens to still be alive.
var drop_runtime := false
## Blip (OI-31): did pressing the room offer get an answer from the relay, and did this phone stay put?
var pressed_room_offer := false
var saw_press_answer := false
var first_code := ""
var written_code := ""
var last_code := ""
var last_join_try := 0.0
## Joiner (OI-32): it reached the re-hosted room and landed on the step that room had already reached.
var saw_joined_step := false


func _ready() -> void:
	role = DevConfig.flag("role")
	if role.is_empty():
		role = "host"

	print("probe[%s] relay: %s" % [role, DevConfig.server_url()])
	drop_runtime = DevConfig.has_flag("drop-runtime")

	if Session.client == null:
		_fail("Session did not create a room client")
		return
	Session.client.story_event.connect(_on_story_event)
	Session.client.server_error.connect(_on_server_error)
	Session.client.reconnecting.connect(_on_reconnecting)
	Session.client.room_renewed.connect(_on_room_renewed)
	Session.client.connection_changed.connect(_on_connection_changed)
	Session.room_changed.connect(_on_room_changed)
	Net.opened.connect(_on_net_opened)

	if role == "host" or role == "survivor":
		var created: Dictionary = Session.create_game(STORY_ID, DevConfig.player_name() + "-" + role)
		if not bool(created.get("ok", false)):
			_fail("create_game failed: %s" % String(created.get("reason", "")))


func _process(delta: float) -> void:
	elapsed += delta
	if finished:
		return
	var limit := SURVIVOR_TIMEOUT_SECONDS if role == "survivor" else TIMEOUT_SECONDS
	if elapsed > limit:
		_fail("timed out after %fs waiting for the other player" % limit)
		return

	if role == "host":
		_run_host()
	elif role == "guest":
		_run_guest()
	elif role == "survivor":
		_run_survivor()
	elif role == "blip":
		_run_blip()
	elif role == "joiner":
		_run_joiner()
	else:
		_fail("unknown role '%s' (host, guest, survivor, blip or joiner)" % role)


func _run_host() -> void:
	var snapshot := Session.client.snapshot
	if snapshot == null:
		return

	if not saw_two_members:
		if snapshot.member_count() >= 2:
			saw_two_members = true
			print("probe[host] room %s now has %d players" % [RoomCode.for_display(snapshot.code), snapshot.member_count()])
		return

	if not announced:
		announced = true
		var started: Dictionary = Session.start_group_play()
		if not bool(started.get("ok", false)):
			_fail("start_group_play failed: %s" % String(started.get("reason", "")))
		return

	if not saw_advance_request:
		return

	# Session's own handler answered the request and published the cursor. The probe lingers so that
	# cursor has actually left the socket before the process quits.
	if elapsed - requested_at > FLUSH_SECONDS:
		_finish()


func _run_guest() -> void:
	var snapshot := Session.client.snapshot
	if snapshot == null:
		# The host writes the join code as soon as its room exists; keep trying until it does.
		if join_attempted and (Net.is_connected_to_server() or Net.connecting()):
			return
		join_attempted = true
		var joined: Dictionary = Session.join_game(_read_code(), DevConfig.player_name() + "-guest")
		if not bool(joined.get("ok", false)):
			Log.info("probe[guest] waiting for a room: %s" % String(joined.get("reason", "")), "NetProbe")
		return

	if not saw_two_members:
		if snapshot.member_count() < 2:
			return
		saw_two_members = true
		if Session.client.my_id() == 0:
			_fail("the relay never told this client its own peer id")
			return
		if Session.client.is_host():
			_fail("the guest was told it is the host")
			return
		print("probe[guest] joined as peer %d in room %s" % [Session.client.my_id(), RoomCode.for_display(snapshot.code)])
		return

	if not saw_game_started:
		saw_game_started = bool(snapshot.started)
		if saw_game_started:
			print("probe[guest] the host started the story at step '%s'" % String(snapshot.story_state.get("step_id", "")))
		return

	# The guest is not allowed to move the group, so it tries anyway: the relay must answer with a
	# refusal this app can show (ADR-0015). Skipping this step would leave the ownership rule unproven
	# over a real socket.
	if not saw_cursor_refusal:
		if not cursor_attempted:
			cursor_attempted = true
			var error := Session.client.publish_cursor(String(snapshot.story_state.get("step_id", "")), {}, {})
			if error != OK:
				_fail("the guest's forbidden cursor could not even be sent (%s)" % error_string(error))
		return

	if not requested:
		requested = true
		var moved: Dictionary = Session.advance_narrative()
		print("probe[guest] asked the host to continue (own step is now '%s', moved=%s)" % [
			Session.runtime.current_step_id if Session.runtime != null else "?", bool(moved.get("ok", false))
		])
		return

	if saw_step_event:
		_finish()


## The relay is killed under this probe by tools/net_smoke.sh. Everything after that is the OI-07
## contract: notice the loss, keep dialling, ask for the room code this phone remembers, take the relay's
## refusal when that room turns out to be gone, and end up hosting the same story again - on the step it
## had reached (OI-32), with the joiner landing on that step too.
func _run_survivor() -> void:
	var snapshot := Session.client.snapshot
	if snapshot == null:
		return
	if first_code.is_empty():
		first_code = snapshot.code
		print("probe[survivor] room %s is up; the script will kill the relay now" % RoomCode.for_display(snapshot.code))
		return

	if not played:
		_walk_into_the_story(snapshot)
		return

	if not saw_retried_dial or not saw_room_gone:
		return

	if snapshot.code == first_code:
		return
	if snapshot.member_count() < 2:
		return
	_check_resumed_room(snapshot)


## OI-32 has to be provable, so the survivor is not merely connected when the relay goes - it is mid-story.
## It starts the story, walks the first narrative steps, and writes the step it reached into a file the
## joiner reads. With `-- --drop-runtime` it then leaves play, which is what a phone that restarted looks
## like: the runtime is gone and only the save is left to rebuild the room from.
func _walk_into_the_story(snapshot: RoomSnapshot) -> void:
	if Session.runtime == null:
		if not bool(snapshot.started):
			var started: Dictionary = Session.start_group_play()
			if not bool(started.get("ok", false)):
				_fail("start_group_play failed: %s" % String(started.get("reason", "")))
				return
			print("probe[survivor] story started at step '%s'" % Session.runtime.current_step_id)
			return
		return

	while advances_tried < STEPS_TO_REACH:
		var moved: Dictionary = Session.advance_narrative()
		if not bool(moved.get("ok", false)):
			# The step is gated by a place this simulated phone is not standing at, so do what a group
			# would do: confirm out loud, which opens the authored fallback (ADR-0014), then move.
			var confirmed: Dictionary = Session.confirm_presence()
			if not bool(confirmed.get("ok", false)):
				print("probe[survivor] stopped at '%s': %s" % [
					Session.runtime.current_step_id, String(moved.get("reason", ""))
				])
				break
			moved = Session.advance_narrative()
			if not bool(moved.get("ok", false)):
				print("probe[survivor] still stuck at '%s': %s" % [
					Session.runtime.current_step_id, String(moved.get("reason", ""))
				])
				break
		advances_tried += 1

	reached_step = Session.runtime.current_step_id
	if reached_step == String(Session.runtime.story.entry_step_id):
		_fail("the survivor never got past the first step, so the resume would prove nothing")
		return
	_write_step(reached_step)
	print("probe[survivor] the story is at step '%s' with %d players" % [
		reached_step, snapshot.member_count()
	])
	if drop_runtime:
		print("probe[survivor] leaving play, so only the save on disk is left to resume from")
		Session.leave_play()
	played = true


func _check_resumed_room(snapshot: RoomSnapshot) -> void:
	if Session.runtime == null:
		_fail("the re-hosted room never put this phone back on the story")
		return
	if Session.runtime.current_step_id != reached_step:
		_fail("the re-hosted room resumed at '%s' instead of the step it had reached ('%s')" % [
			Session.runtime.current_step_id, reached_step
		])
		return
	saw_resumed_step = true
	if not snapshot.started:
		_fail("the re-hosted room was never told the story had already started")
		return
	if String(snapshot.story_state.get("step_id", "")) != reached_step:
		_fail("the room's cursor is '%s', not the step this phone resumed on ('%s')" % [
			String(snapshot.story_state.get("step_id", "")), reached_step
		])
		return
	saw_room_started_again = true
	print("probe[survivor] room %s resumed on step '%s' with %d players after %s" % [
		RoomCode.for_display(snapshot.code), Session.runtime.current_step_id, snapshot.member_count(), renewed_kind
	])
	_finish()


## A phone that was not in the room when the relay died, and has to find it by the code written in the
## code file - re-read every attempt, because the survivor rewrites it with its new code (OI-07).
func _run_joiner() -> void:
	var snapshot := Session.client.snapshot
	if snapshot != null:
		if snapshot.member_count() < 2:
			return
		if Session.client.is_host():
			_fail("the joiner was told it is the host of the room it joined")
			return
		if not snapshot.started:
			# The survivor re-hosts the room and announces the resumed cursor; a join that beat it waits
			# for the announcement rather than failing on a room that is one message from started.
			return
		var expected := _read_step()
		if Session.runtime == null:
			if elapsed > 12.0:
				_fail("the joiner never was put on the story the room had already started")
			return
		if not expected.is_empty() and Session.runtime.current_step_id != expected:
			_fail("the joiner landed on '%s' instead of the room's step '%s'" % [
				Session.runtime.current_step_id, expected
			])
			return
		saw_joined_step = true
		print("probe[joiner] joined room %s as peer %d, %d players, on step '%s'" % [
			RoomCode.for_display(snapshot.code), Session.client.my_id(), snapshot.member_count(),
			Session.runtime.current_step_id
		])
		_finish()
		return

	if elapsed - last_join_try < JOIN_TRY_SECONDS:
		return
	last_join_try = elapsed
	var code := _read_code()
	if code.is_empty():
		print("probe[joiner] no code written yet")
		return
	var joined: Dictionary = Session.join_game(code, DevConfig.player_name() + "-joiner")
	if not bool(joined.get("ok", false)):
		print("probe[joiner] could not ask for room %s: %s" % [
			RoomCode.for_display(code), String(joined.get("reason", ""))
		])


## A member that drops its own socket while the relay stays up, which is what wifi going out looks like
## from a phone. The relay is never touched: this probe must notice its own loss, dial back, ask for the
## room by the code it remembers, land on the step the group is on, and keep playing (OI-07).
func _run_blip() -> void:
	var snapshot := Session.client.snapshot
	if snapshot == null:
		if elapsed - last_join_try < JOIN_TRY_SECONDS:
			return
		last_join_try = elapsed
		var code := _read_code()
		if code.is_empty():
			print("probe[blip] no code written yet")
			return
		Session.join_game(code, DevConfig.player_name() + "-blip")
		return

	if first_code.is_empty():
		if snapshot.member_count() < 2 or not snapshot.started or not Net.is_connected_to_server():
			return
		first_code = snapshot.code
		print("probe[blip] playing in room %s; dropping the socket as if wifi went out" % RoomCode.for_display(snapshot.code))
		Net.drop_connection("probe walked out of range")
		return

	if not saw_rejoined:
		return
	if snapshot.code != first_code:
		_fail("the re-join landed in %s instead of the room it left (%s)" % [
			RoomCode.for_display(snapshot.code), RoomCode.for_display(first_code)
		])
		return
	if snapshot.member_count() < 2:
		return
	if Session.runtime == null:
		_fail("the room came back but this phone was never put back on the story")
		return
	if Session.client.rejoining():
		_fail("the client still thinks its room is unresolved")
		return

	print("probe[blip] back in room %s at step '%s' with %d players" % [
		RoomCode.for_display(snapshot.code), Session.runtime.current_step_id, snapshot.member_count()
	])
	if not pressed_room_offer:
		# OI-31: the request the problem screen's "Try room ABC-DE2 again" button makes, sent over a real
		# socket. The relay still has this peer in the room, so it answers the ask for that room with the
		# room - an idempotent re-join rather than a refusal - and what has to hold is that the phone is
		# left standing in the same room rather than hung, split in two, or bounced out of it.
		pressed_room_offer = true
		var pressed := Session.retry_room()
		print("probe[blip] pressed the room offer: %s" % JSON.stringify(pressed))
		return
	if not saw_press_answer:
		return
	if not Session.in_room() or Session.room_code() != first_code:
		_fail("the relay's answer moved this phone out of the room it was standing in")
		return
	if Session.client.rejoining():
		_fail("the relay's answer left this phone still waiting for a room it is already in")
		return
	if not requested:
		requested = true
		print("probe[blip] the room offer was answered and left this phone in %s" % RoomCode.for_display(first_code))
		var moved: Dictionary = Session.advance_narrative()
		print("probe[blip] asked the host to continue (moved=%s)" % bool(moved.get("ok", false)))
		return
	if saw_step_event:
		_finish()


func _on_reconnecting(attempt: int, total: int, wait_seconds: float, reason: String) -> void:
	saw_reconnecting = true
	print("probe[%s] relay lost (%s); retry %d of %d in %.1fs" % [role, reason, attempt, total, wait_seconds])


func _on_net_opened(info: Dictionary) -> void:
	if bool(info.get("retried", false)):
		saw_retried_dial = true
		print("probe[%s] dial succeeded after retrying" % role)


func _on_room_renewed(info: Dictionary) -> void:
	renewed_kind = String(info.get("kind", ""))
	saw_rejoined = renewed_kind == "rejoined"
	# The relay's own words are the proof that this client asked for the room it remembered, so the
	# probe reads the refusal out of the renewal rather than expecting a separate error (OI-07).
	if String(info.get("reason", "")).contains(ROOM_GONE_TEXT):
		saw_room_gone = true
	print("probe[%s] room renewed: %s" % [role, JSON.stringify(info)])


## A `connection_changed(false, ...)` is the transport saying it stopped trying. For a probe that is
## meant to survive a relay restart, that is the failure itself (OI-07).
func _on_connection_changed(connected: bool, reason: String) -> void:
	if connected:
		return
	_fail("the client stopped trying to reach the relay: %s" % reason)


func _on_room_changed(snapshot: RoomSnapshot) -> void:
	if snapshot == null:
		return
	print("probe[%s] room state: %s" % [role, snapshot.describe()])
	last_code = snapshot.code
	if pressed_room_offer:
		# A `room_state` is the relay's answer to the room this phone asked for again (OI-31).
		saw_press_answer = true
	if (role == "host" or role == "survivor") and snapshot.code != written_code:
		written_code = snapshot.code
		_write_code(snapshot.code)


func _on_story_event(type: String, payload: Dictionary) -> void:
	print("probe[%s] relayed %s: %s" % [role, type, JSON.stringify(payload)])
	match type:
		NetMsg.TYPE_GAME_STARTED:
			saw_game_started = true
		NetMsg.TYPE_STEP_ADVANCED:
			saw_step_event = true
		NetMsg.TYPE_ADVANCE_REQUEST:
			# The host saw the request; its Session has already answered it with a cursor.
			saw_advance_request = true
			requested_at = elapsed


func _on_server_error(text: String) -> void:
	print("probe[%s] relay refused: %s" % [role, text])
	if role == "guest" and text.contains(REFUSAL_TEXT):
		saw_cursor_refusal = true
	if text.contains(ROOM_GONE_TEXT):
		saw_room_gone = true
	if pressed_room_offer:
		# Any answer counts: the relay may hand back the room or refuse the ask (OI-31).
		saw_press_answer = true


func _read_code() -> String:
	if not FileAccess.file_exists(CODE_FILE):
		return ""
	return FileAccess.get_file_as_string(CODE_FILE).strip_edges()


func _write_code(code: String) -> void:
	var file := FileAccess.open(CODE_FILE, FileAccess.WRITE)
	if file == null:
		Log.warn("Could not write %s" % CODE_FILE, "NetProbe")
		return
	file.store_string(code)
	file.close()
	print("probe[%s] join code %s written to %s" % [role, RoomCode.for_display(code), CODE_FILE])


## The step the survivor had reached, written for the joiner to compare its own landing against (OI-32).
## Same trick as the code file: two processes, one directory, no channel between them.
func _write_step(step_id: String) -> void:
	var file := FileAccess.open(STEP_FILE, FileAccess.WRITE)
	if file == null:
		Log.warn("Could not write %s" % STEP_FILE, "NetProbe")
		return
	file.store_string(step_id)
	file.close()
	print("probe[%s] reached step '%s' written to %s" % [role, step_id, STEP_FILE])


func _read_step() -> String:
	if not FileAccess.file_exists(STEP_FILE):
		return ""
	return FileAccess.get_file_as_string(STEP_FILE).strip_edges()


func _finish() -> void:
	if finished:
		return
	finished = true

	if role == "host":
		_require(saw_two_members, "a second player joined the room")
		_require(saw_advance_request, "the guest's request to continue came back over the socket")
	elif role == "guest":
		_require(saw_game_started, "the host's game_started arrived")
		_require(saw_cursor_refusal, "the relay refused the guest's attempt to move the group")
		_require(saw_step_event, "the host's cursor arrived at the guest")
	elif role == "survivor":
		# The whole of OI-07 in one run: the loss was noticed, the dial was retried rather than
		# abandoned, the remembered room code was asked for and taken no for an answer, and the same
		# story is being hosted again in a room a second phone reached - on the step this phone had
		# reached, not at the beginning (OI-32).
		_require(saw_reconnecting, "the client noticed the relay died and started retrying")
		_require(saw_retried_dial, "a retry actually got the socket back")
		_require(saw_room_gone, "the client asked for the room code it remembered")
		_require(renewed_kind == "recreated", "the client re-created its room instead of quitting")
		_require(first_code != written_code, "the re-created room has a new code")
		_require(not reached_step.is_empty(), "the survivor was mid-story when the relay went")
		_require(saw_resumed_step, "the re-created room resumed on the step it had reached")
		_require(saw_room_started_again, "the re-created room was told the story had already started")
	elif role == "blip":
		# The common case rather than the dramatic one: the relay never went away, this phone did, and
		# the room it came back to is the same room with the same code (OI-07).
		_require(saw_reconnecting, "the client noticed its own connection had gone")
		_require(saw_retried_dial, "a retry got the socket back")
		_require(saw_rejoined, "the client was back in a room")
		_require(first_code == last_code and not first_code.is_empty(), "the room it rejoined is the one it left")
		_require(saw_step_event, "the host's cursor reached the phone that came back")
		# OI-31: pressing the room offer is a real request, and the relay's answer does not unseat the
		# phone that pressed it.
		_require(saw_press_answer, "pressing the room offer got an answer from the relay")
	else:
		_require(not last_code.is_empty(), "the joiner reached the survivor's re-created room")
		_require(saw_joined_step, "the joiner landed on the step the room had already reached")

	if failures.is_empty():
		print("PROBE OK [%s]" % role)
		get_tree().quit(0)
		return

	for line: String in failures:
		print("FAIL  [probe/%s] %s" % [role, line])
	Log.save_to_file()
	get_tree().quit(1)


func _require(condition: bool, label: String) -> void:
	if not condition:
		failures.append(label)


func _fail(reason: String) -> void:
	if finished:
		return
	failures.append(reason)
	_finish()
