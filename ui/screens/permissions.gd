extends ScreenBase
## The sentence in front of the OS prompt (ADR-0018, OI-03).
##
## A location request that arrives with no explanation is the one people deny, and the story cannot ask
## again without asking the OS. So this screen renders what each permission this story needs is for, in
## the app's own words, and only then offers the button that asks - while keeping the way through that
## does not need it: a clue gated on a place can still be confirmed out loud by the group (ADR-0008).
##
## The rows come from the loaded story's manifest, not from a list this screen keeps by hand - the same
## rule that keeps a dev aid from knowing a story's places by hand (ADR-0007).

var story_id: String = ""
var rows_box: VBoxContainer
var hint_label: Label
var continue_button: Button


func build() -> void:
	name = "PermissionRationale"
	story_id = String(params.get("story_id", App.selected_story_id))
	set_heading(tr("PERMISSION_TITLE"))
	set_subheading(tr("PERMISSION_SUB"))

	rows_box = VBoxContainer.new()
	rows_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rows_box.add_theme_constant_override("separation", UiMetrics.GAP)
	add_control(rows_box)

	hint_label = UiStyle.muted(tr("PERMISSION_CONTINUE_HINT"))
	hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint_label.visible = false
	add_control(hint_label)

	continue_button = UiStyle.button(tr("PERMISSION_CONTINUE"), true)
	continue_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	continue_button.pressed.connect(_on_continue_pressed)
	add_control(continue_button)

	build_rows()


func build_rows() -> void:
	for child in rows_box.get_children():
		rows_box.remove_child(child)
		child.queue_free()

	var story: Story = Session.story
	if story == null or story.id != story_id:
		# The story this explanation was about is not loaded any more, so there is nothing to ask for.
		# Say so on the status line rather than showing an empty promise of a prompt.
		set_status(tr("COMMON_LOAD_FAILED"))
		return

	var refused := false
	for row: Dictionary in PermissionFlow.rows_for_manifest(story.manifest):
		var state := int(row["state"])
		var caption := UiStyle.label("%s - %s" % [
			tr(String(row["label_key"])),
			tr(PermissionFlow.status_key(state)),
		], UiMetrics.FONT_H2)
		caption.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		rows_box.add_child(caption)

		var rationale := UiStyle.body(tr(String(row["rationale_key"])))
		rationale.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		rows_box.add_child(rationale)

		if PermissionFlow.may_be_asked(state):
			var ask := UiStyle.button(tr("PERMISSION_ASK"))
			ask.pressed.connect(_on_ask_pressed.bind(String(row["capability"])))
			rows_box.add_child(ask)
		if state == SensorProvider.Permission.DENIED or state == SensorProvider.Permission.UNSUPPORTED:
			refused = true

	# The reassurance belongs on the screen a player is about to press "no" on, not in a help page:
	# refusing a permission is a playable state, not a broken phone.
	hint_label.visible = refused


func _on_ask_pressed(capability: String) -> void:
	var state: int = Sensors.request_permission(capability)
	Log.info("Permission asked for '%s': %s" % [capability, PermissionFlow.status_text(state)], "PermissionScreen")
	if state == SensorProvider.Permission.GRANTED:
		set_feedback(tr("PERMISSION_GRANTED_FEEDBACK"), true)
	elif state == SensorProvider.Permission.DENIED:
		set_feedback(tr("PERMISSION_DENIED_FEEDBACK"), false)
	else:
		set_feedback(tr("PERMISSION_UNSUPPORTED_FEEDBACK"), false)
	build_rows()


func _on_continue_pressed() -> void:
	# App marked this story explained when it put the explanation in front of the player, so coming
	# here only opens the story: the way out of the explanation is the story, never the explanation
	# again (ADR-0018, OI-03).
	App.open_play()
