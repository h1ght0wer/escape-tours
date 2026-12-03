extends ScreenBase
## Shown when something blocked the app: a story that failed validation, a relay that
## refused a join, a lost connection. It always keeps the technical detail reachable,
## because the person who needs a story lint report is usually the person who wrote the story.
##
## It also offers the way out. A refusal that only states a reason is a dead end, so the kind of
## refusal - decided by `Session._refusal` - picks what this screen puts under the message: a Download
## button, an "update the app" line, or "this relay does not carry it" (ADR-0014, OI-30).
##
## A lost room is offered the same way, by the kind `Session.room_loss()` decided: press that room again,
## or join a code somebody has just read out loud (ADR-0016, OI-31).

var details_label: Label
var copy_button: Button
var download_button: Button

var _download_story_id: String = ""
## True when this screen found something to press about a room, which is what the story reload is not.
var _room_action := false
## True when the thing that failed is a save file rather than a story, which needs its own offer (OI-17).
var _save_action := false


func build() -> void:
	name = "ProblemScreen"
	set_heading(tr("PROBLEM_TITLE"))

	var message := String(params.get("message", App.message))
	var details := String(params.get("details", ""))

	var message_label := UiStyle.label(message, UiMetrics.FONT_H2, UiStyle.BAD)
	add_control(message_label)

	# The most common cause of a blocked story is a bad story file, so offer the lint tool. A save that
	# cannot be read is the opposite case - the story is fine, the file is not - so it names the file
	# instead of telling the player their progress is safe (ADR-0011, OI-17).
	_save_action = bool(params.get("save_problem", false))
	if _save_action:
		add_control(UiStyle.muted(tr("PROBLEM_SAVE_HINT") % SaveStore.save_path(String(params.get("story_id", "")))))
	else:
		add_control(UiStyle.muted(tr("PROBLEM_HINT")))

	if not details.is_empty():
		details_label = UiStyle.muted(details)
		details_label.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
		add_control(details_label)

	# A reason with nothing to press is a dead end, so the screen offers the one thing that could fix
	# it. Which one that is was decided by `Session._refusal`, which knows all three facts (OI-30) - except
	# when what failed is a save file, which is neither downloadable nor an authoring problem (OI-17).
	var refused_story_id := String(params.get("story_id", ""))
	if _save_action:
		_offer_save_way_out(refused_story_id)
	else:
		_offer_way_out(String(params.get("kind", Session.REFUSAL_NONE)), refused_story_id)

	# A lost room is a different problem from a refused story, and it gets its own offer: press the room
	# again, or join a code somebody has just read out (ADR-0016, OI-31).
	_offer_room_way_out()

	add_spacer()

	# Reloading a story is not what fixes a room, and re-running a resume is not what fixes a save this
	# build cannot read, so those retries only stand when the screen has nothing else to offer.
	if not _room_action and not _save_action:
		var retry_button := UiStyle.button(tr("PROBLEM_RETRY"), true)
		retry_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		retry_button.pressed.connect(_on_retry)
		add_control(retry_button)

	copy_button = UiStyle.quiet_button(tr("PROBLEM_COPY"))
	copy_button.pressed.connect(_on_copy_details.bind(message + "\n" + details))
	add_control(copy_button)

	var menu_button := UiStyle.quiet_button(tr("COMPLETE_MENU"))
	menu_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	menu_button.pressed.connect(App.enter_menu)
	add_control(menu_button)

	if _room_action:
		set_status(tr("PROBLEM_STATUS_ROOM"))
	elif _save_action:
		set_status(tr("PROBLEM_STATUS_SAVE"))
	else:
		set_status(tr("PROBLEM_STATUS"))


func go_back() -> void:
	App.enter_menu()


## The way out, chosen by the kind of refusal (ADR-0014, OI-30). A story that needs a newer app must
## not be offered as a download - it would be downloaded and refused again - and a story this relay has
## never heard of cannot be fetched at all, so saying so is the honest offer.
func _offer_way_out(kind: String, story_id: String) -> void:
	match kind:
		Session.REFUSAL_DOWNLOAD:
			download_button = UiStyle.button(tr("PROBLEM_DOWNLOAD") % Catalog.title_for(story_id), true)
			download_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			download_button.pressed.connect(_on_download_pressed.bind(story_id))
			add_control(download_button)
			add_control(UiStyle.muted(tr("PROBLEM_DOWNLOAD_HINT")))
		Session.REFUSAL_APP_VERSION:
			add_control(UiStyle.muted(tr("PROBLEM_APP_VERSION") % AppVersion.current()))
		Session.REFUSAL_CATALOG:
			add_control(UiStyle.muted(tr("PROBLEM_NOT_IN_CATALOG")))
		_:
			# A story that is here and still refused is an authoring problem, and the lint tool is
			# the way out for whoever wrote it.
			if not story_id.is_empty():
				add_control(UiStyle.muted(tr("PROBLEM_LINT_HINT") % story_id))


## The way out of a lost room, chosen by the kind `Session.room_loss()` decided (ADR-0016, OI-31). Only
## the phone that started a room may start it again, so a host is offered its own room - the relay answers
## it with the same refusal that makes it restart - and a member is offered the join screen, which is the
## place a code read out loud can be typed in.
func _offer_room_way_out() -> void:
	match String(params.get("room_loss", "")):
		Session.ROOM_LOSS_RETRY:
			var code := String(params.get("code", ""))
			var text := tr("PROBLEM_ROOM_RETRY_UNKNOWN")
			if not code.is_empty():
				text = tr("PROBLEM_ROOM_RETRY") % RoomCode.for_display(code)
			var room_button := UiStyle.button(text, true)
			room_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			room_button.pressed.connect(_on_room_retry)
			add_control(room_button)
			add_control(UiStyle.muted(tr("PROBLEM_ROOM_RETRY_HINT")))
			_room_action = true
		Session.ROOM_LOSS_NEW_CODE:
			var join_button := UiStyle.button(tr("PROBLEM_ROOM_JOIN"), true)
			join_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			join_button.pressed.connect(App.join_game)
			add_control(join_button)
			add_control(UiStyle.muted(tr("PROBLEM_ROOM_JOIN_HINT")))
			_room_action = true


## The way out of a save this build cannot read (ADR-0011, OI-17). Neither a download nor a story lint has
## anything to do with it. Removing the file is the only way the story can be started again, so it stands as
## a button and is never done by itself.
func _offer_save_way_out(story_id: String) -> void:
	var discard_button := UiStyle.button(tr("PROBLEM_DISCARD_SAVE"), true)
	discard_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	discard_button.pressed.connect(_on_discard_save.bind(story_id))
	add_control(discard_button)
	add_control(UiStyle.muted(tr("PROBLEM_DISCARD_HINT") % story_id))


func _on_discard_save(story_id: String) -> void:
	var discarded := Session.discard_unreadable_save(story_id)
	if not bool(discarded["ok"]):
		set_feedback(String(discarded["reason"]), false)
		return
	# The player pressed "start again", so the story is started again - from its first step, on a save this
	# build can write and read.
	var started := Session.start_solo(story_id)
	if not bool(started["ok"]):
		report_load_failure(started)
		return
	App.select_story(story_id)
	App.open_play()


func _on_room_retry() -> void:
	var started := Session.retry_room()
	if not bool(started["ok"]):
		set_feedback(String(started["reason"]), false)
		return
	# A phone waiting on a relay belongs on a lobby: that is where "reconnecting, attempt 1 of 6" is said,
	# where the code stays on screen, and where the relay's answer lands (OI-07). A member that gets back
	# in is moved onto the group's step by `Session._sync_member_with_room`, which opens the story again.
	var story_id := String(params.get("story_id", App.selected_story_id))
	if story_id.is_empty():
		App.join_game()
		return
	App.open_lobby(story_id)


func _on_download_pressed(story_id: String) -> void:
	_download_story_id = story_id
	var started := Catalog.download_story(story_id)
	if not bool(started["ok"]):
		set_feedback(String(started["reason"]), false)
		return
	download_button.disabled = true
	set_feedback(tr("PROBLEM_DOWNLOADING"), true)
	if not Catalog.download_finished.is_connected(_on_download_finished):
		Catalog.download_finished.connect(_on_download_finished)


func _on_download_finished(story_id: String, ok: bool, reason: String) -> void:
	if story_id != _download_story_id:
		return
	if ok:
		# The story is on the device now, so the refusal has no reason left - try it again.
		_on_retry()
		return
	download_button.disabled = false
	set_feedback(reason, false)


func _on_retry() -> void:
	# Retrying means re-running whatever App was doing: reopening the last story is the
	# useful case (a story that failed on a transient load error). When the refusal itself named a
	# story - a group story the host started - that is the one to retry, not whatever this phone
	# had open before (ADR-0014, OI-30).
	var story_id := String(params.get("story_id", App.selected_story_id))
	if story_id.is_empty():
		App.enter_menu()
		return
	var result := Session.load_story(story_id)
	if bool(result["ok"]):
		App.open_play()
	else:
		set_feedback(String(result["reason"]), false)


func _on_copy_details(text: String) -> void:
	DisplayServer.clipboard_set(text)
	set_feedback(tr("PROBLEM_COPIED"), true)