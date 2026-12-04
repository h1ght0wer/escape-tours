extends ScreenBase
## Lists bundled and installed stories, and can download a story pack listed in a remote
## catalog. The story id is what Session and the relay exchange; the title is only display.

var list_container: VBoxContainer
var busy_label: Label


func build() -> void:
	name = "StoryBrowser"
	set_heading(tr("STORY_BROWSER_TITLE"))
	set_subheading(tr("STORY_BROWSER_SUB"))

	list_container = VBoxContainer.new()
	list_container.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list_container.add_theme_constant_override("separation", UiMetrics.GAP)
	add_control(list_container)

	busy_label = UiStyle.muted("")
	busy_label.visible = false
	add_control(busy_label)

	add_spacer()
	var refresh_button := UiStyle.quiet_button(tr("STORY_BROWSER_REFRESH_REMOTE"))
	refresh_button.pressed.connect(_on_refresh_remote)
	add_control(refresh_button)

	Catalog.catalog_changed.connect(_rebuild)
	Catalog.download_finished.connect(_on_download_finished)
	_rebuild()


func _rebuild() -> void:
	for child in list_container.get_children():
		child.queue_free()

	var entries: Array[Dictionary] = Catalog.entries()
	if entries.is_empty():
		add_control(UiStyle.body(tr("STORY_BROWSER_EMPTY")))
		return

	for entry: Dictionary in entries:
		_add_entry(entry)

	# A remote entry that was refused is invisible unless the screen says so - whoever published
	# the catalog otherwise has no clue why their story never appears (ADR-0014).
	for refused: Dictionary in Catalog.rejected_entries():
		var line := "%s: %s" % [
			String(refused.get("id", "")),
			String(refused.get("reason", "")),
		]
		add_control(UiStyle.muted(tr("STORY_BROWSER_REFUSED") % line))


func _add_entry(entry: Dictionary) -> void:
	var story_id := String(entry.get("id", ""))
	var installed := Catalog.is_installed(story_id)
	var playable := Catalog.is_playable(story_id)
	var manifest := Catalog.manifest_for(story_id)
	var subtitle := _subtitle_for(entry, manifest, installed or playable)

	var card := UiStyle.card(Catalog.title_for(story_id), subtitle)
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list_container.add_child(card)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", UiMetrics.GAP)
	card.get_child(0).add_child(row)

	var play_button := UiStyle.button(tr("STORY_BROWSER_PLAY"))
	play_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	play_button.disabled = not playable
	play_button.pressed.connect(_on_play.bind(story_id))
	row.add_child(play_button)

	if not playable:
		var install_button := UiStyle.quiet_button(tr("STORY_BROWSER_DOWNLOAD"))
		# Disabled with a reason the entry actually failed on, rather than a button that would
		# only fail after a tap (Catalog.entry_problem, ADR-0014).
		install_button.disabled = not Catalog.is_downloadable(story_id)
		install_button.pressed.connect(_on_download.bind(story_id))
		row.add_child(install_button)


func _subtitle_for(entry: Dictionary, manifest: Dictionary, installed: bool) -> String:
	var parts: PackedStringArray = []
	parts.append(tr("STORY_BROWSER_INSTALLED") if installed else tr("STORY_BROWSER_DOWNLOADABLE"))
	var difficulty := String(manifest.get("difficulty", ""))
	if not difficulty.is_empty():
		parts.append(difficulty)
	var minutes := int(manifest.get("duration_min", 0))
	if minutes > 0:
		parts.append(tr("STORY_BROWSER_MINUTES") % minutes)
	var sensors: Variant = manifest.get("required_sensors", [])
	if sensors is Array and not (sensors as Array).is_empty():
		parts.append(tr("STORY_BROWSER_SENSORS") % ", ".join(sensors as Array))
	return " | ".join(parts)


func _on_play(story_id: String) -> void:
	App.select_story(story_id)
	var result := Session.load_story(story_id)
	if not bool(result["ok"]):
		report_load_failure(result)
		return
	App.open_play()


func _on_download(story_id: String) -> void:
	var result := Catalog.download_story(story_id)
	if not bool(result["ok"]):
		# A story the store refuses to fetch stays on screen after the feedback line clears,
		# because the player has no other way to learn why (ADR-0014).
		set_status(tr("STORY_BROWSER_REFUSED") % String(result["reason"]))
		set_feedback(String(result["reason"]), false)
		return
	busy_label.text = tr("STORY_BROWSER_DOWNLOADING")
	busy_label.visible = true


func _on_refresh_remote() -> void:
	var result := Catalog.refresh_remote()
	if not bool(result["ok"]):
		set_feedback(String(result["reason"]), false)


func _on_download_finished(story_id: String, ok: bool, reason: String) -> void:
	busy_label.visible = false
	if ok:
		_rebuild()
		set_feedback(tr("STORY_BROWSER_DOWNLOADED"), true)
	else:
		var text := tr("STORY_BROWSER_REFUSED") % ("%s: %s" % [story_id, reason])
		set_status(text)
		set_feedback(text, false)