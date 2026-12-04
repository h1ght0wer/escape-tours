class_name Hud
extends VBoxContainer
## Always-visible strip during play: where you are in the story, who is with you, and
## whether the device can see the world.
##
## The location line matters more than it looks: it is how a group tells "the phone cannot
## confirm we are here" apart from "we are not there yet", which is the difference between
## a fallback prompt and a wrong clue.
##
## The root is a container, not a bare Control: a plain Control never lays out its children,
## which left the panel at a collapsed rect and wrapped every label one character per line.

var story_title: Label
var chapter_label: Label
var progress_bar: ProgressBar
var progress_label: Label
var team_label: Label
var location_label: Label
## The group line as it reads when the connection is fine, so a phone that gets its room back can put it
## back instead of leaving a warning on screen (OI-07).
var group_text: String = ""


func _ready() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var panel := UiStyle.panel()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(panel)

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", UiMetrics.GAP_SMALL)
	panel.add_child(column)

	story_title = UiStyle.label("", UiMetrics.FONT_H2)
	column.add_child(story_title)

	chapter_label = UiStyle.muted("")
	column.add_child(chapter_label)

	progress_bar = ProgressBar.new()
	progress_bar.min_value = 0.0
	progress_bar.max_value = 1.0
	progress_bar.step = 0.01
	progress_bar.show_percentage = false
	progress_bar.custom_minimum_size = Vector2(0, 24)
	progress_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_child(progress_bar)

	progress_label = UiStyle.muted("")
	column.add_child(progress_label)

	team_label = UiStyle.muted("")
	column.add_child(team_label)

	location_label = UiStyle.muted("")
	column.add_child(location_label)


func apply_progress(progress: Dictionary) -> void:
	story_title.text = String(progress.get("story_title", ""))
	var chapter_index := int(progress.get("chapter_index", 0))
	var chapter_count := int(progress.get("chapter_count", 0))
	chapter_label.text = "Chapter %d of %d" % [chapter_index, chapter_count] if chapter_count > 0 else ""
	progress_bar.value = float(progress.get("percent", 0.0))
	progress_label.text = "%d of %d clues solved" % [int(progress.get("solved_count", 0)), int(progress.get("step_count", 0))]


func apply_team(names: PackedStringArray, code: String) -> void:
	if names.is_empty():
		team_label.text = tr("HUD_PLAYING_ALONE")
		group_text = team_label.text
		return
	team_label.text = "%s: %s" % [RoomCode.for_display(code), ", ".join(names)]
	group_text = team_label.text


func apply_location(text: String, ok: bool) -> void:
	location_label.text = text
	location_label.add_theme_color_override("font_color", UiStyle.MUTED if ok else UiStyle.BAD)


func apply_connection(connected: bool, reason: String) -> void:
	if connected:
		# Back in the room: the group line replaces the warning it was swapped for (OI-07).
		team_label.text = group_text
		team_label.add_theme_color_override("font_color", UiStyle.MUTED)
		return
	team_label.text = reason
	team_label.add_theme_color_override("font_color", UiStyle.BAD)


## A temporary drop, said as a count rather than as a failure: the room is usually still there and this
## phone is dialling its way back (OI-07).
func apply_reconnecting(attempt: int, total: int) -> void:
	team_label.text = tr("NET_RECONNECTING") % [attempt, total]
	team_label.add_theme_color_override("font_color", UiStyle.ACCENT)