extends ScreenBase
## Everyone waits here until the host starts the story.
##
## The join code is shown large for the group that is still arriving, and the member list
## is what tells the host whether it is worth starting now. A member sees the same screen
## with Start hidden and a "waiting for the host" line instead.

var code_label: Label
var code_hint: Label
var member_list: VBoxContainer
var start_button: Button
var leave_button: Button
var share_button: Button


func build() -> void:
	name = "Lobby"
	set_heading(tr("LOBBY_TITLE"))

	var story_id := String(params.get("story_id", App.selected_story_id))
	set_subheading(tr("LOBBY_STORY") + ": " + Catalog.title_for(story_id))

	code_label = UiStyle.label(tr("LOBBY_CODE_WAITING"), UiMetrics.FONT_CODE, UiStyle.ACCENT)
	code_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	add_control(code_label)

	code_hint = UiStyle.muted(tr("LOBBY_CODE_HINT"))
	code_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	add_control(code_hint)

	add_spacer()

	var members_header := UiStyle.label(tr("LOBBY_PLAYERS"), UiMetrics.FONT_H2)
	add_control(members_header)
	member_list = VBoxContainer.new()
	member_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	member_list.add_theme_constant_override("separation", UiMetrics.GAP_SMALL)
	add_control(member_list)

	start_button = UiStyle.button(tr("COMMON_START_GAME"), true)
	start_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	start_button.pressed.connect(_on_start_pressed)
	add_control(start_button)

	share_button = UiStyle.quiet_button(tr("LOBBY_COPY_CODE"))
	share_button.pressed.connect(_on_copy_code)
	add_control(share_button)

	leave_button = UiStyle.quiet_button(tr("LOBBY_LEAVE"))
	leave_button.pressed.connect(_on_leave_pressed)
	add_control(leave_button)

	Session.room_changed.connect(_on_room_changed)
	Session.team_event.connect(_on_team_event)
	Session.server_message.connect(_on_server_message)
	Session.story_refused.connect(_on_story_refused)
	Session.reconnecting.connect(_on_reconnecting)
	Session.room_renewed.connect(_on_room_renewed)
	_paint(Session.client.snapshot)


func _paint(snapshot: RoomSnapshot) -> void:
	if snapshot == null:
		code_label.text = tr("LOBBY_NOT_CONNECTED")
		start_button.visible = false
		share_button.visible = false
		return

	code_label.text = RoomCode.for_display(snapshot.code)
	start_button.visible = snapshot.i_am_host()
	share_button.visible = true

	for child in member_list.get_children():
		child.queue_free()
	for peer_id: int in snapshot.members:
		var info: Dictionary = snapshot.members[peer_id]
		var who := String(info.get("name", "player"))
		if snapshot.is_host(peer_id):
			who = "%s (%s)" % [who, tr("LOBBY_HOST")]
		if snapshot.is_refused(peer_id):
			who = "%s (%s)" % [who, tr("LOBBY_CANNOT_PLAY")]
		var row := UiStyle.body(who)
		member_list.add_child(row)

	if not snapshot.i_am_host():
		# With one writer of the group's cursor (ADR-0015), a member waiting on the host has to be able
		# to see who it is waiting on - especially after the room handed the role over.
		set_status(
			tr("GROUP_HOST_NOW") % snapshot.member_name(snapshot.host_peer_id)
			if snapshot.started
			else tr("LOBBY_WAITING_FOR_HOST")
		)


func _on_room_changed(snapshot: RoomSnapshot) -> void:
	_paint(snapshot)


## A drop the client is still retrying is a status line, not a dead end: the room is usually still
## running and this phone is dialling back into it (OI-07).
func _on_reconnecting(attempt: int, total: int, _wait_seconds: float, _reason: String) -> void:
	set_status(tr("NET_RECONNECTING") % [attempt, total])


## The room this phone lost came back, or had to be started again under a new code: the sentence is the
## team feed's (Session emits it, OI-07), and what the lobby adds is the code a group reads out loud.
func _on_room_renewed(_info: Dictionary) -> void:
	_paint(Session.client.snapshot)


func _on_team_event(text: String) -> void:
	set_feedback(text, true)


func _on_server_message(text: String) -> void:
	set_feedback(text, false)


## The host started a story this phone cannot play. Saying "waiting for the host" while that is true
## would be a lie, and the lobby is the wrong place for a Download button, so the refusal goes to the
## problem screen with its kind attached - that is the screen that can offer one (ADR-0014, OI-30).
func _on_story_refused(story_id: String, reason: String) -> void:
	set_status(tr("TEAM_STORY_REFUSED"))
	report_load_failure(Session.refusal_record(story_id, reason))


func _on_start_pressed() -> void:
	var result := Session.start_group_play()
	if not bool(result["ok"]):
		set_feedback(String(result["reason"]), false)


func _on_copy_code() -> void:
	var code := Session.room_code()
	if code.is_empty():
		return
	DisplayServer.clipboard_set(RoomCode.for_display(code))
	set_feedback(tr("LOBBY_COPIED"), true)


func _on_leave_pressed() -> void:
	Session.leave_room()
	App.enter_menu()