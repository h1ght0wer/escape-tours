extends Node
## The one place that knows what you are playing and who you are playing with
## (autoload name: `Session`).
##
## Solo play, hosting a room and joining someone else's room all end up in the same
## StoryRuntime; only `play_mode` and whether a SessionClient is attached differ. Screens
## read this autoload and never touch the relay or the story engine directly.
##
## In a room, this file is also where ADR-0015 lives: a player's action is published as a fact about
## that player, and only the host publishes the group's cursor. Everyone applies the same facts to
## their own runtime, so the group converges on the host's state rather than on whoever pressed last.

signal story_started(story: Story, mode: String)
signal step_changed(step: StoryStep, info: Dictionary)
signal feedback(ok: bool, message: String, step_id: String)
signal story_completed(story: Story)
signal room_changed(snapshot: RoomSnapshot)
signal team_event(text: String)
signal connection_state(connected: bool, reason: String)
## The relay went away and this phone is dialling it again (OI-07). `connection_state` stays quiet while
## this is happening: a room that is about to come back is not a lost one.
signal reconnecting(attempt: int, total: int, wait_seconds: float, reason: String)
## What became of the room after a lost connection (OI-07): `kind` is "rejoined", "recreating",
## "recreated" or "gone", with the codes that changed.
signal room_renewed(info: Dictionary)
signal server_message(text: String)
signal story_refused(story_id: String, reason: String)

var client: SessionClient = null
var story: Story = null
var runtime: StoryRuntime = null
var play_mode: String = "solo"
var last_problem: String = ""
var last_story_id: String = ""
## The last refusal this phone was given, in the shape a screen acts on: reason, story_id and kind
## (ADR-0014, OI-30). A member that cannot play the host's story reaches its problem screen through a
## signal rather than through the call that failed, so the kind has to travel with it.
var last_refusal: Dictionary = {}


func _ready() -> void:
	client = SessionClient.new()
	client.room_ready.connect(_on_room_ready)
	client.story_event.connect(_on_story_event)
	client.server_error.connect(_on_server_error)
	client.connection_changed.connect(_on_connection_changed)
	client.peer_joined.connect(_on_peer_joined)
	client.peer_left.connect(_on_peer_left)
	client.host_changed.connect(_on_host_changed)
	client.reconnecting.connect(_on_reconnecting)
	client.room_renewed.connect(_on_room_renewed)


## True while this phone is trying to get back to the room it was in (OI-07). `App` reads it to keep a
## playing group on its screen instead of throwing it at the problem screen for a blip.
func is_reconnecting() -> bool:
	if Net.is_reconnecting():
		return true
	return client != null and client.rejoining()


## What a lost room is, and therefore what a screen may offer for it (OI-31).
##
## `retry_room` is for a phone that may press its own room again: either the relay still has it, or this
## phone started it and is the only one allowed to restart it (ADR-0016). `new_code` is for a member whose
## room is gone and cannot be restarted by it, so the only way back into a group is a code somebody has
## just read out.
const ROOM_LOSS_RETRY := "retry_room"
const ROOM_LOSS_NEW_CODE := "new_code"


## True while this phone wants a room it is not in. `wanted_room()` is kept across a lost connection and
## a give-up on purpose - only a deliberate leave clears it - so the room is still describable when the
## problem screen needs to offer something about it (ADR-0016, OI-31).
func wanting_room() -> bool:
	return client != null and not client.wanted_room().is_empty()


## The room this phone lost, in the shape a screen acts on: which kind of loss it is, the code it was
## asking for, the story it was playing, and whether it was the one that started the room. This is the
## room version of `last_refusal` (ADR-0014, OI-30): the kind is decided here because this is the only
## place that knows both the room and the relay's answer to it.
func room_loss(kind: String) -> Dictionary:
	var room := client.wanted_room()
	return {
		"room_loss": kind,
		"code": String(room.get("code", "")),
		"story_id": String(room.get("story_id", "")),
		"was_host": bool(room.get("was_host", false)),
	}


## Pressing the room this phone gave up on, again, with the whole retry budget spent on it (OI-31). A
## member asks for the code it remembers; a host does the same thing and takes the relay's refusal, which
## is exactly what makes it start its own room again - the one thing only a room's first phone may do
## (ADR-0016). Nothing here creates a room directly: a second phone inventing one would split the group.
func retry_room() -> Dictionary:
	if not wanting_room():
		return {"ok": false, "reason": "there is no room this phone remembers"}
	return client.retry_room()


# --- Starting something ------------------------------------------------------

## A story this device cannot play is a refusal, and a refusal says what to do about it (ADR-0014,
## OI-30): update the app, fetch the story, or accept that this relay does not carry it.
const REFUSAL_APP_VERSION := "app_version"
const REFUSAL_DOWNLOAD := "download"
const REFUSAL_CATALOG := "catalog"
const REFUSAL_NONE := "none"


## Loads (and validates) a story without starting it. Returns {"ok", "story", "reason"}, plus
## "refused": true when the story is not on this device or failed validation - that reason has to
## reach the player on the problem screen, not just as a line that fades away (ADR-0009, ADR-0014).
func load_story(story_id: String) -> Dictionary:
	last_problem = ""
	var story_dir := Catalog.story_dir_for(story_id)
	if story_dir.is_empty():
		# Catalog refuses to build a path from an id it cannot trust - a story id can arrive
		# from a relay message, so it is treated as untrusted input here too (ADR-0014).
		last_problem = "unknown story '%s'" % story_id
		Log.story_problem(story_id, last_problem)
		return _refusal(story_id, last_problem)
	var result := StoryLoader.load_from_dir(story_dir, String(Settings.get_value("locale", "en")), App.app_version())
	if not bool(result["ok"]):
		var problems: PackedStringArray = result["errors"]
		last_problem = "; ".join(problems)
		for problem: String in problems:
			Log.story_problem(story_id, problem)
		return _refusal(story_id, last_problem, bool(result.get("needs_app_version", false)))

	story = result["story"]
	last_story_id = story.id
	return {"ok": true, "story": story, "reason": ""}


## The refusal in the shape screens act on. `kind` is decided here rather than in a screen because
## this is the one place that knows all three facts: what the validator refused over, what the catalog
## could supply, and what this relay has never heard of.
func _refusal(story_id: String, reason: String, needs_app_version: bool = false) -> Dictionary:
	var kind := REFUSAL_NONE
	if needs_app_version:
		# Downloading it would only land the same refusal on the device again.
		kind = REFUSAL_APP_VERSION
	elif Catalog.is_downloadable(story_id):
		kind = REFUSAL_DOWNLOAD
	elif Catalog.entry_for(story_id).is_empty():
		kind = REFUSAL_CATALOG
	var refusal: Dictionary = {
		"ok": false,
		"story": null,
		"refused": true,
		"reason": reason,
		"story_id": story_id,
		"kind": kind,
	}
	last_refusal = refusal
	return refusal


## The refusal a screen should show for a story and reason. `load_story` recorded one itself; a refusal
## that arrived from the room is the same refusal seen from the other end, and re-asking the catalog is
## what says whether this phone could fetch the story (ADR-0014, OI-30).
func refusal_record(story_id: String, reason: String) -> Dictionary:
	if not last_refusal.is_empty() and String(last_refusal.get("story_id", "")) == story_id:
		return last_refusal
	return _refusal(story_id, reason)


func start_solo(story_id: String) -> Dictionary:
	var loaded := load_story(story_id)
	if not bool(loaded["ok"]):
		return loaded

	play_mode = "solo"
	_detach_room_state()
	runtime = StoryRuntime.new(story)
	runtime.step_entered.connect(_on_runtime_step)
	runtime.step_solved.connect(_on_runtime_solved)
	runtime.step_failed.connect(_on_runtime_failed)
	runtime.story_finished.connect(_on_runtime_finished)

	var entered: Dictionary = runtime.start()
	if not bool(entered["ok"]):
		last_problem = String(entered["reason"])
		return {"ok": false, "story": story, "reason": last_problem}

	story_started.emit(story, play_mode)
	return {"ok": true, "story": story, "reason": ""}


## Hosting: create a room on the relay and wait in the lobby until Start is pressed.
func create_game(story_id: String, player_name: String) -> Dictionary:
	var loaded := load_story(story_id)
	if not bool(loaded["ok"]):
		return loaded
	play_mode = "host"
	return client.create_room(story_id, player_name, App.app_version())


func join_game(code: String, player_name: String) -> Dictionary:
	play_mode = "member"
	return client.join_room(code, player_name, App.app_version())


## Host presses Start: everyone in the room is moved onto the same story state. A member asking to
## start is refused here rather than being allowed to publish a `game_started` the relay would have
## to reject (ADR-0015).
func start_group_play() -> Dictionary:
	if story == null:
		return {"ok": false, "reason": "no story selected"}
	if client.snapshot == null:
		return {"ok": false, "reason": "you are not in a room yet"}
	if not is_host():
		return {"ok": false, "reason": tr("COMMON_HOST_ONLY")}

	runtime = StoryRuntime.new(story)
	_wire_runtime_signals()
	var entered: Dictionary = runtime.start()
	if not bool(entered["ok"]):
		return {"ok": false, "reason": String(entered["reason"])}

	var error := client.announce_started(runtime.state_dict(), runtime.progress())
	if error != OK:
		Log.warn("Could not announce game start (%s)" % error_string(error), "Session")
	story_started.emit(story, play_mode)
	return {"ok": true, "reason": ""}


## Resuming reads the save before anything is rebuilt. That order is the point (ADR-0011, OI-17): a save
## this build cannot read is refused here rather than being started over with a fresh step-one runtime,
## which is how a resume would otherwise write over the progress the file still holds.
func resume_saved(story_id: String) -> Dictionary:
	var saved := SaveStore.read_save(story_id)
	if not bool(saved["ok"]):
		return _save_refusal(story_id, String(saved["reason"]))
	var loaded := start_solo(story_id)
	if not bool(loaded["ok"]):
		return loaded
	var restored: Dictionary = runtime.restore_state(saved["state"] as Dictionary)
	if not bool(restored.get("ok", false)):
		# `start_solo()` left the runtime standing on step one. Dropping it is what keeps the next
		# automatic save - a pause, a focus loss, a quit - from writing that over the save on disk.
		runtime = null
		return _save_refusal(
			story_id,
			String(restored.get("reason", "the saved state does not fit the story '%s'" % story_id))
		)
	return restored


## The refusal shape for a save that cannot be resumed. `save_problem` is what tells `ProblemScreen` to
## offer discarding a file instead of downloading or re-linting a story, and this deliberately does not go
## through `_refusal()`: a broken save says nothing about whether the story is downloadable (ADR-0014).
func _save_refusal(story_id: String, reason: String) -> Dictionary:
	last_problem = reason
	Log.warn("Resume refused for '%s': %s" % [story_id, reason], "Session")
	return {
		"ok": false,
		"story": null,
		"refused": true,
		"reason": reason,
		"story_id": story_id,
		"kind": REFUSAL_NONE,
		"save_problem": true,
	}


## The one way an unreadable save is removed: the player pressed the button for it. Refusing when the save
## reads fine is what makes this a repair for a broken file rather than a shortcut that loses progress.
func discard_unreadable_save(story_id: String) -> Dictionary:
	if not SaveStore.has_save(story_id):
		return {"ok": false, "reason": "there is no saved progress for '%s'" % story_id}
	if bool(SaveStore.read_save(story_id)["ok"]):
		return {
			"ok": false,
			"reason": "the save for '%s' is readable, so there is nothing to discard" % story_id,
		}
	SaveStore.clear_save(story_id)
	Log.info("Discarded the unreadable save for '%s' at the player's request" % story_id, "Session")
	return {"ok": true, "reason": ""}



# --- Gameplay actions ---------------------------------------------------------

func submit_answer(answer: Variant) -> Dictionary:
	if runtime == null:
		return {"ok": false, "reason": "not playing"}
	var result := runtime.submit_answer(answer)
	var step_id := String(result.get("step_id", ""))
	var message := story.text(String(result.get("message_id", "")))

	if bool(result["ok"]):
		feedback.emit(true, message, step_id)
		# Solving is a fact about the player who solved it. Only the host turns a fact into the
		# group's next step, which is what makes two phones solving the same clue move the group
		# exactly once (ADR-0015).
		_publish_fact(NetMsg.TYPE_STEP_SOLVED, step_id)
		if is_host():
			_publish_cursor()
		save_progress()
	else:
		feedback.emit(false, message, step_id)
		_relay(NetMsg.TYPE_STEP_FAILED, {
			"story_id": story.id,
			"step_id": step_id,
			"kind": _step_kind(step_id),
			"tries": int(result.get("tries", 0)),
			# The human-readable reason stays local: it is the one text that could contain
			# a spoiler, and every phone already renders its own failure message.
			"by": client.my_id(),
		})
	return result


## Pressing Continue on a narrative or confirmation step. The press always takes effect on this
## phone; a member then asks the host to move the group, and the host's cursor is what the room
## converges on (ADR-0015).
func advance_narrative() -> Dictionary:
	if runtime == null:
		return {"ok": false, "reason": "not playing"}
	var pressed_step_id := runtime.current_step_id
	var moved := runtime.advance()
	if bool(moved.get("ok", false)):
		if is_host():
			_publish_cursor()
		else:
			_relay(NetMsg.TYPE_ADVANCE_REQUEST, {
				"story_id": story.id,
				"step_id": pressed_step_id,
				"by": client.my_id(),
			})
		save_progress()
	return moved


func retry_gate() -> Dictionary:
	return runtime.retry_gate() if runtime != null else {"ok": false, "reason": "not playing"}


func confirm_presence() -> Dictionary:
	if runtime == null:
		return {"ok": false, "reason": "not playing"}
	var confirmed := runtime.confirm_fallback()
	if bool(confirmed.get("ok", false)):
		_publish_fact(NetMsg.TYPE_FALLBACK_CONFIRMED, runtime.current_step_id)
		if is_host():
			# `fallback_applied` is part of the cursor: a phone that never learned the group confirmed
			# out loud stays at the clue still gated.
			_publish_cursor()
		save_progress()
	return confirmed


func use_hint(index: int = 0) -> Dictionary:
	if runtime == null:
		return {"ok": false, "reason": "not playing"}
	if not bool(Settings.get_value("hints_enabled", true)):
		return {"ok": false, "reason": "hints are switched off in Settings"}
	var hint := runtime.use_hint(index)
	if bool(hint.get("ok", false)):
		_relay(NetMsg.TYPE_HINT_USED, {
			"story_id": story.id,
			"step_id": runtime.current_step_id,
			"hint_index": index,
			"by": client.my_id(),
		})
	return hint


func current_step() -> StoryStep:
	return runtime.current_step() if runtime != null else null


## The current step and its gate in the shape `step_changed` emits. A screen that opens after
## the runtime already announced the step (auto-play, a room the host started, a resumed save)
## uses this to paint itself immediately instead of waiting for the next announcement.
func current_step_info() -> Dictionary:
	if runtime == null:
		return {}
	var step := runtime.current_step()
	if step == null:
		return {}

	var gate: Dictionary = runtime.last_gate
	return {
		"step": step,
		"gate": gate,
		"fallback_applied": runtime.fallback_applied.has(step.id),
		"gates": gate.get("gates", {}),
		"progress": runtime.progress(),
	}


func progress() -> Dictionary:
	return runtime.progress() if runtime != null else {}


func is_playing() -> bool:
	return runtime != null and not runtime.finished


## Safe story-text lookup for screens: falls back to the key itself when no story is
## loaded (or the id is missing), so a UI bug shows the key instead of an empty label.
func text(text_id: String) -> String:
	if text_id.is_empty():
		return ""
	if story == null:
		return text_id
	return story.text(text_id)


func save_progress() -> void:
	if runtime == null or story == null:
		return
	if runtime.finished:
		SaveStore.clear_save(story.id)
		return
	SaveStore.save_progress(story.id, runtime.state_dict(), runtime.progress())


func leave_play() -> void:
	if runtime != null:
		save_progress()
	runtime = null


func leave_room() -> void:
	client.leave_room()
	room_changed.emit(null)


func room_code() -> String:
	return client.room_code()


func room_names() -> PackedStringArray:
	return client.player_names()


func is_host() -> bool:
	return client.is_host()


func in_room() -> bool:
	return client.snapshot != null


func describe() -> String:
	var room := client.snapshot.describe() if client.snapshot != null else "no room"
	return "%s | %s | %s" % [play_mode, room, runtime.describe() if runtime != null else "no runtime"]


# --- Signal plumbing ----------------------------------------------------------

func _wire_runtime_signals() -> void:
	runtime.step_entered.connect(_on_runtime_step)
	runtime.step_solved.connect(_on_runtime_solved)
	runtime.step_failed.connect(_on_runtime_failed)
	runtime.story_finished.connect(_on_runtime_finished)


func _detach_room_state() -> void:
	if client.snapshot != null and client.is_host():
		client.leave_room()


func _relay(type: String, payload: Dictionary) -> void:
	if client.snapshot == null:
		return
	var error := client.publish_event(type, payload)
	if error != OK and error != ERR_UNCONFIGURED:
		Log.warn("Could not relay %s (%s)" % [type, error_string(error)], "Session")


## One member's action, described without a cursor: what happened, on which step, by whom. Facts are
## the only thing a member may publish (ADR-0015).
func _publish_fact(type: String, step_id: String) -> void:
	_relay(type, {
		"story_id": story.id,
		"step_id": step_id,
		"kind": _step_kind(step_id),
		"by": client.my_id(),
	})


## The group's cursor, and the host's only privilege. It always says where this phone stands now, so
## a late joiner and a drifted member both land on the same step.
func _publish_cursor() -> void:
	if runtime == null or client.snapshot == null or not is_host():
		return
	var error := client.publish_cursor(runtime.current_step_id, runtime.progress(), runtime.state_dict())
	if error != OK:
		Log.warn("Could not publish the group's progress (%s)" % error_string(error), "Session")


func _step_kind(step_id: String) -> String:
	if story == null:
		return ""
	var step: StoryStep = story.step(step_id)
	return step.kind if step != null else ""


## A fact from the room takes effect here too, but only on the step this phone is standing on -
## StoryRuntime refuses it otherwise. Then, and only if this phone is the host, the cursor is
## republished: even when the host refuses the request, publishing is what converges the room on the
## host's state instead of leaving a member that moved its own phone ahead of everyone (ADR-0015).
func _apply_group_fact(type: String, payload: Dictionary) -> void:
	if runtime == null:
		return
	var step_id := String(payload.get("step_id", ""))
	var applied: Dictionary = {}
	match type:
		NetMsg.TYPE_STEP_SOLVED:
			applied = runtime.complete_step_from_group(step_id)
		NetMsg.TYPE_FALLBACK_CONFIRMED:
			applied = runtime.confirm_gate_from_group(step_id)
		_:
			return

	if not bool(applied.get("ok", false)):
		Log.warn("Ignored group fact '%s' on step '%s': %s" % [
			type, step_id, String(applied.get("reason", ""))
		], "Session")
	else:
		save_progress()
	_publish_cursor()


## A member cannot move the group, so it asked. The host honours it against its own gate, and
## publishes either way for the same reason as above.
func _handle_advance_request(payload: Dictionary) -> void:
	if runtime == null or not is_host():
		return
	var step_id := String(payload.get("step_id", ""))
	if runtime.current_step_id != step_id:
		Log.info("Host ignored a Continue request: it is on step '%s', not '%s'" % [
			runtime.current_step_id, step_id
		], "Session")
		_publish_cursor()
		return

	var moved := runtime.advance()
	if not bool(moved.get("ok", false)):
		Log.warn("Host kept the group on step '%s': %s" % [
			step_id, String(moved.get("reason", ""))
		], "Session")
	else:
		save_progress()
	_publish_cursor()


## A member that cannot load the story the room is playing says so out loud (ADR-0014): the full
## reason goes to its own problem screen through `story_refused`, and a short one-line version goes to
## the room so the host is not watching a phone that will never move.
func _report_group_refusal(story_id: String, reason: String) -> void:
	_relay(NetMsg.TYPE_STORY_UNAVAILABLE, {
		"story_id": story_id,
		"reason": NetMsg.trim_reason(reason),
		"by": client.my_id(),
	})
	story_refused.emit(story_id, reason)


func _on_runtime_step(step: StoryStep, gate: Dictionary) -> void:
	step_changed.emit(step, {
		"gate": gate,
		"fallback_applied": runtime.fallback_applied.has(step.id),
		"gates": gate.get("gates", {}),
		"progress": runtime.progress(),
	})


func _on_runtime_solved(_step: StoryStep) -> void:
	# feedback.emit already happened in submit_answer so a solved clue is not shown twice.
	pass


func _on_runtime_failed(_step: StoryStep, message_id: String, _result: Dictionary) -> void:
	feedback.emit(false, story.text(message_id), _step.id)


func _on_runtime_finished(finished_story: Story) -> void:
	story_completed.emit(finished_story)


func _on_room_ready(snapshot: RoomSnapshot) -> void:
	room_changed.emit(snapshot)
	team_event.emit(tr("TEAM_ROOM_SIZE") % [
		RoomCode.for_display(snapshot.code), snapshot.member_count()
	])
	# A phone that walks into a room the host already started has only the `room_state` the relay handed it
	# to go on - no `game_started` is coming for a story that began before it arrived. This is where it gets
	# put on the step the group is on (ADR-0015). A phone already standing on this story is left where it
	# stands: its own progress is what the host's cursor converges on, not what a repaint overwrites.
	if snapshot != null and not snapshot.i_am_host() and runtime == null:
		_sync_member_with_room(snapshot)


func _on_story_event(type: String, payload: Dictionary) -> void:
	match type:
		NetMsg.TYPE_GAME_STARTED:
			var story_id := String(payload.get("story_id", ""))
			var loaded := load_story(story_id)
			if not bool(loaded["ok"]):
				# ADR-0014: a story this device cannot play is a refusal, and the room has to hear
				# about it - a member that never moves otherwise looks like one that is not paying
				# attention.
				_report_group_refusal(story_id, String(loaded["reason"]))
				return
			runtime = StoryRuntime.new(story)
			_wire_runtime_signals()
			runtime.restore_state(payload.get("story_state", {}) as Dictionary)
			story_started.emit(story, play_mode)
		NetMsg.TYPE_STEP_ADVANCED:
			if runtime != null:
				runtime.restore_state(payload.get("story_state", {}) as Dictionary)
		NetMsg.TYPE_STEP_SOLVED:
			feedback.emit(true, tr("TEAM_STEP_SOLVED") % _actor_name(payload), String(payload.get("step_id", "")))
			_apply_group_fact(type, payload)
		NetMsg.TYPE_STEP_FAILED:
			feedback.emit(false, tr("TEAM_STEP_FAILED") % _actor_name(payload), String(payload.get("step_id", "")))
		NetMsg.TYPE_HINT_USED:
			team_event.emit(tr("TEAM_HINT_USED") % _actor_name(payload))
		NetMsg.TYPE_FALLBACK_CONFIRMED:
			team_event.emit(tr("TEAM_FALLBACK_CONFIRMED") % _actor_name(payload))
			_apply_group_fact(type, payload)
		NetMsg.TYPE_ADVANCE_REQUEST:
			_handle_advance_request(payload)
		NetMsg.TYPE_STORY_UNAVAILABLE:
			team_event.emit(tr("TEAM_STORY_UNAVAILABLE") % [
				_actor_name(payload), String(payload.get("reason", ""))
			])


func _on_server_error(text: String) -> void:
	last_problem = text
	server_message.emit(text)


func _on_connection_changed(connected: bool, reason: String) -> void:
	connection_state.emit(connected, reason)


func _on_reconnecting(attempt: int, total: int, wait_seconds: float, reason: String) -> void:
	reconnecting.emit(attempt, total, wait_seconds, reason)


## The room this phone lost is back, or the relay had lost it and this phone started it again under a new
## code (OI-07). The group has to be told which code is live now, and a room is a team fact: it goes out on
## the team feed so the play screen carries it as well as the lobby.
func _on_room_renewed(info: Dictionary) -> void:
	room_renewed.emit(info)
	match String(info.get("kind", "")):
		"rejoined":
			team_event.emit(tr("NET_ROOM_REJOINED") % RoomCode.for_display(String(info.get("code", ""))))
			_sync_member_with_room(client.snapshot)
		"recreating":
			team_event.emit(tr("NET_ROOM_RECREATING") % RoomCode.for_display(String(info.get("code", ""))))
		"recreated":
			team_event.emit(tr("NET_ROOM_RECREATED") % [
				RoomCode.for_display(String(info.get("old_code", ""))),
				RoomCode.for_display(String(info.get("code", ""))),
			])
			_resume_recreated_room()


		"gone":
			# A member may not restart a room it did not start (ADR-0016), so this one has to be told who
			# to ask. `App` turns this kind into a problem screen that can act on it (OI-31).
			team_event.emit(tr("NET_ROOM_GONE") % RoomCode.for_display(String(info.get("code", ""))))


## A room this phone had to start again is a new room, and a new room has no cursor - so the group would be
## back at step one even though this phone is not (ADR-0017, OI-32). What it is seeded from is this phone's
## own progress: the runtime it is still standing on, or the save it wrote on the way there. Both are read
## before `announce_started()`, because announcing is what makes the host's cursor the room's truth
## (ADR-0015) - and a save this build cannot read is a refusal, not a licence to start the group over
## quietly (OI-17).
func _resume_recreated_room() -> void:
	if client.snapshot == null or not is_host():
		return
	var story_id := client.snapshot.story_id
	if story_id.is_empty():
		return
	var state: Dictionary = {}
	var progress: Dictionary = {}
	if runtime != null and story != null and story.id == story_id and not runtime.finished:
		state = runtime.state_dict()
		progress = runtime.progress()
	elif SaveStore.has_save(story_id):
		var saved := SaveStore.read_save(story_id)
		if not bool(saved["ok"]):
			last_problem = String(saved["reason"])
			Log.warn("A re-hosted room could not be resumed: %s" % last_problem, "Session")
			team_event.emit(tr("NET_ROOM_RESUME_FAILED") % last_problem)
			return
		var loaded := load_story(story_id)
		if not bool(loaded["ok"]):
			_report_group_refusal(story_id, String(loaded["reason"]))
			return
		runtime = StoryRuntime.new(story)
		_wire_runtime_signals()
		var restored: Dictionary = runtime.restore_state(saved["state"] as Dictionary)
		if not bool(restored.get("ok", false)):
			runtime = null
			last_problem = String(restored.get("reason", "the saved state does not fit the story"))
			Log.warn("A re-hosted room could not be resumed: %s" % last_problem, "Session")
			team_event.emit(tr("NET_ROOM_RESUME_FAILED") % last_problem)
			return
		state = runtime.state_dict()
		progress = runtime.progress()
	else:
		# Nothing to resume: this room had not started yet, so the ordinary lobby and Start remain the
		# way play begins, and nothing here pretends a step was recovered.
		return

	var error := client.announce_started(state, progress)
	if error != OK:
		# Same treatment as `start_group_play()`: this phone is back on its step whatever the relay did
		# with the announcement, and the cursor this phone publishes on its next press carries it.
		Log.warn("Could not announce the resumed room (%s)" % error_string(error), "Session")
	story_started.emit(story, play_mode)
	# The live code is in this sentence because it is the line a screen is left showing: the feed keeps one
	# line on a screen, and this one arrives after "this phone started a new room: %s". A group that has to
	# read a code out loud gets it from the sentence it is looking at (ADR-0016, OI-32).
	team_event.emit(tr("NET_ROOM_RESUMED") % [
		RoomCode.for_display(client.snapshot.code),
		int(progress.get("solved_count", 0)),
		int(progress.get("step_count", 0)),
	])
	Log.info("Session: re-hosted room %s on step '%s' from this phone's own progress" % [
		client.snapshot.code, runtime.current_step_id
	], "Session")


## A member that walks back into a room has to be told where the group got to while it was away. The
## `room_state` it is handed carries the host's cursor, and this is the one moment when applying it is
## unambiguous: the group is ahead of this phone and this phone has nothing of its own to lose
## (ADR-0015, OI-07). The host is excluded because its own runtime is the cursor everyone follows.
func _sync_member_with_room(snapshot: RoomSnapshot) -> void:
	if snapshot == null or snapshot.i_am_host():
		return
	if not snapshot.started or snapshot.story_state.is_empty():
		return
	if runtime == null or story == null or story.id != snapshot.story_id:
		var loaded := load_story(snapshot.story_id)
		if not bool(loaded["ok"]):
			_report_group_refusal(snapshot.story_id, String(loaded["reason"]))
			return
		runtime = StoryRuntime.new(story)
		_wire_runtime_signals()
	runtime.restore_state(snapshot.story_state)
	story_started.emit(story, play_mode)
	Log.info("Session: rejoined %s at step '%s'" % [
		snapshot.code, runtime.current_step_id
	], "Session")


func _on_peer_joined(info: Dictionary) -> void:
	team_event.emit(tr("TEAM_JOINED") % String(info.get("name", "a player")))


func _on_peer_left(info: Dictionary) -> void:
	team_event.emit(tr("TEAM_LEFT") % String(info.get("name", "a player")))


## The room handed the right to move the group over (ADR-0015): the host left, or the host stopped
## answering a request. Say who it is - a group with one writer has to see who the writer is now - and
## if it is this phone, publish where it stands straight away instead of waiting for the next press,
## because the room has been waiting long enough to give up on the old host.
func _on_host_changed(info: Dictionary) -> void:
	var i_am_new_host := bool(info.get("i_am_new_host", false))
	var line := (
		tr("GROUP_HOST_NOW_YOU")
		if i_am_new_host
		else tr("GROUP_HOST_NOW") % String(info.get("name", "a player"))
	)
	if String(info.get("reason", "")) == RoomSnapshot.CHANGE_STALLED:
		line = "%s (%s)" % [line, tr("GROUP_HOST_STALLED")]
	team_event.emit(line)
	if i_am_new_host:
		_publish_cursor()


func _actor_name(payload: Dictionary) -> String:
	var by := int(payload.get("by", 0))
	if client.snapshot != null and by != 0:
		return client.snapshot.member_name(by)
	return "A player"