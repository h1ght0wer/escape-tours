extends ScreenBase
## Shown when the runtime reaches the terminal step. Offers a replay and a way back to the
## menu; a finished story clears its local save so Resume does not offer a completed run.

func build() -> void:
	name = "StoryComplete"
	var story_id := String(params.get("story_id", App.selected_story_id))
	set_heading(tr("COMPLETE_TITLE"))
	set_subheading(Catalog.title_for(story_id))

	var progress := Session.progress()
	if not progress.is_empty():
		add_control(UiStyle.body("%d/%d" % [int(progress.get("solved_count", 0)), int(progress.get("step_count", 0))]))
		add_control(UiStyle.muted(tr("COMPLETE_TRIES") + ": " + str(int(progress.get("tries_total", 0)))))
		add_control(UiStyle.muted(tr("COMPLETE_HINTS") + ": " + str(int(progress.get("hints_total", 0)))))

	add_spacer()

	var again_button := UiStyle.button(tr("COMPLETE_PLAY_AGAIN"), true)
	again_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	again_button.pressed.connect(_on_play_again)
	add_control(again_button)

	var stories_button := UiStyle.button(tr("COMPLETE_OTHER_STORY"), true)
	stories_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	stories_button.pressed.connect(App.browse_stories)
	add_control(stories_button)

	var menu_button := UiStyle.quiet_button(tr("COMPLETE_MENU"))
	menu_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	menu_button.pressed.connect(App.enter_menu)
	add_control(menu_button)

	set_status(tr("COMPLETE_STATUS"))


func _on_play_again() -> void:
	var story_id := String(params.get("story_id", App.selected_story_id))
	var result := Session.start_solo(story_id)
	if not bool(result["ok"]):
		report_load_failure(result)
		return
	App.open_play()