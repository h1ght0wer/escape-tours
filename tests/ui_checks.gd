extends Node
## Screen checks: every script in the project compiles, every screen the app can navigate to
## builds, and the hosting screen survives the button a player would actually press.
##
## Why this exists: a screen script with a parse or analysis error is invisible until someone
## opens that screen. `-- --auto-play` only ever loads the play screen, and the engine and
## relay checks never touch UI at all - which is how a broken `create_game.gd` reached a click.
##
## Run with: tools/run_checks.sh
## (or godot --headless --path . res://tests/ui_checks.tscn)

const STORY_ID := "harbour_windows"
## A floor, not an exact count: this catches a whole area of the project missing (or not imported),
## which is what hid a broken screen once. `tests/ui_checks.gd` prints the number it found.
const EXPECTED_SCRIPTS := 72
const NAME_LIMIT := 24

var checks := CheckReport.new("ui")
var container: Control = null
var _key_pattern: RegEx = RegEx.create_from_string("^[A-Z0-9_]{4,}$")

## What the app told the room, captured so a check can read the sentence a player would see.
var _team_lines: PackedStringArray = []


func _ready() -> void:
	container = Control.new()
	container.name = "UiCheckContainer"
	container.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(container)

	_check_scripts_compile()
	_check_screen_scenes()
	App.bootstrap(container)
	Session.team_event.connect(_collect_team)
	await _check_keyboard_scrolls_the_focused_field_above_it()
	_check_navigation()
	_check_host_screen()
	await _check_group_refusal()
	_check_refusal_offers()
	_check_group_host_handover()
	_check_reconnecting_is_not_a_dead_end()
	_check_a_gave_up_room_offers_a_way_back()
	_check_debug_panel()
	_check_puzzle_views()
	await _check_an_unreadable_save_says_so()
	await _check_a_recreated_room_keeps_its_step()
	await _check_a_permission_is_explained_before_it_is_asked()

	Router.clear()
	if checks.report() == 0:
		get_tree().quit(0)
		return
	Log.save_to_file()
	get_tree().quit(1)


## Loads every .gd in the project. A parse or analysis failure makes load() return null, which
## is the exact failure mode that used to surface only when a player opened the screen.
func _check_scripts_compile() -> void:
	var scripts: PackedStringArray = []
	_collect_scripts("res://", scripts)
	if scripts.is_empty():
		print("note  [ui] no .gd sources to compile (normal in an exported build)")
		return

	# A floor, not an exact count: the failure this catches is a subtree missing from the project, not
	# one script added. The count is printed so a drop is visible even when the floor still passes.
	checks.check(
		"the whole project is here to compile",
		scripts.size() >= EXPECTED_SCRIPTS,
		"found %d scripts, expected at least %d" % [scripts.size(), EXPECTED_SCRIPTS]
	)
	print("note  [ui] %d .gd sources found under res://" % scripts.size())

	var broken: PackedStringArray = []
	for path: String in scripts:
		var script := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_REUSE) as GDScript
		if script == null:
			broken.append(path)
			continue
		# A script that failed to parse or analyse still loads as a GDScript resource;
		# the tell is that it cannot be instantiated.
		if not script.can_instantiate():
			broken.append(path)
	checks.check("every script parses and compiles", broken.is_empty(), ", ".join(broken))


## Directories that hold no source of this project. `android/` is the Android build template Godot
## extracts when a gradle export runs (gitignored, regenerated on every export, and it carries the
## engine's own instrumented test scripts, which cannot compile outside an engine build); `tmp/` is
## scratch. Both were turning `tools/run_checks.sh` red for reasons that have nothing to do with
## the app - the check is about the scripts this project ships.
const SKIPPED_SOURCE_DIRS: PackedStringArray = ["android", "tmp"]


func _collect_scripts(path: String, found: PackedStringArray) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return

	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		if dir.current_is_dir():
			if not entry.begins_with(".") and not SKIPPED_SOURCE_DIRS.has(entry):
				_collect_scripts(path + entry + "/", found)
		elif entry.ends_with(".gd"):
			found.append(path + entry)
		entry = dir.get_next()
	dir.list_dir_end()


## Every scene App can navigate to must load and instantiate as a Control.
func _check_screen_scenes() -> void:
	var paths: PackedStringArray = []
	for key: Variant in App.SCENES:
		paths.append(String(App.SCENES[key]))
	paths.sort()
	checks.check(
		"App registers one scene per app state",
		paths.size() == 10,
		str(paths)
	)

	for path: String in paths:
		var label := "screen loads: %s" % path.trim_prefix("res://")
		if not ResourceLoader.exists(path):
			checks.check(label, false, "the scene file is missing")
			continue

		var packed: PackedScene = ResourceLoader.load(path)
		if packed == null:
			checks.check(label, false, "the scene did not load")
			continue

		var screen: Control = packed.instantiate()
		checks.check(label, screen is Control, "script on %s may not compile" % path)
		if screen != null:
			screen.free()


func _expect_screen(description: String, expected_name: String) -> ScreenBase:
	var screen: Control = Router.current_screen()
	var base := screen as ScreenBase
	var got := "none" if screen == null else String(screen.name)
	checks.check(
		description,
		screen != null and _name_matches(got, expected_name),
		"got '%s' at %s" % [got, Router.current_path()]
	)
	if base == null:
		return null

	checks.check(
		"%s builds content" % expected_name,
		base.content.get_child_count() > 0,
		"%d controls" % base.content.get_child_count()
	)
	checks.check(
		"%s heading is translated text, not a raw key" % expected_name,
		not _looks_like_untranslated_key(base.heading_label.text),
		base.heading_label.text
	)
	return base


## Godot numbers repeat nodes under the same parent (MainMenu, MainMenu2, ...), which is
## cosmetic: the screen is still the one App asked for.
func _name_matches(got: String, expected_name: String) -> bool:
	var pattern := RegEx.create_from_string("^%s[0-9]*$" % expected_name)
	return pattern.search(got) != null


## Every UI string goes through tr(); a lone ALL_CAPS token is a key that never got a row.
func _looks_like_untranslated_key(text: String) -> bool:
	return _key_pattern.search(text) != null


## Walks the app the way a player walks it, and asserts which screen comes back.
func _check_navigation() -> void:
	_expect_screen("the menu is the first screen", "MainMenu")
	checks.check("back at the menu is a request to quit, not a dead end", not App.handle_back(), App.state_name())

	App.browse_stories()
	_expect_screen("story browser opens", "StoryBrowser")
	App.open_settings()
	_expect_screen("settings opens", "Settings")
	# The hierarchy in App.PUSH_FROM makes back from a child land on its parent. Settings is a child
	# of the menu, so here the parent is the menu - and only the menu can ask the app to quit.
	checks.check("back from a sub-screen goes home instead of quitting", App.handle_back(), Router.current_path())
	_expect_screen("back landed on the menu", "MainMenu")

	App.create_game()
	_expect_screen("hosting screen opens", "CreateGame")
	App.join_game()
	_expect_screen("join screen opens", "JoinGame")
	App.open_lobby(STORY_ID)
	_expect_screen("lobby opens even with no room", "Lobby")

	_check_play_screen()
	_check_complete_and_problem()


## OI-33: the Android on-screen keyboard covers the field being edited, and the dev-only relay
## field on Settings is the one that gets covered. It is the last editable row of a single
## scrollable column, and a ScrollContainer can only ever bring the *end of its content* to the
## bottom of the viewport. Measured before this was fixed, at a 1080x2400 phone-shaped viewport:
## the settings column offered 552 px of lift where a 1100 px keyboard needed 630, and the fix's
## assumed 420 px keyboard made it conclude there was nothing to fix at all.
##
## So the check states the keyboard height itself (`ScreenBase.forced_keyboard_height`) across the
## range a phone IME measures, and runs the screen at a phone shape instead of the headless square.
## The v0.2.2 version asserted against the same constant the fix assumed, at a 1920x1920 viewport
## where the numbers happened to land to the pixel, so it could not have failed. Headless is also
## not a platform `ScreenBase` believes can have a keyboard, which makes the desktop half provable:
## focusing a field there must scroll nothing.
const PHONE_SHAPE := Vector2i(1080, 2400)
const KEYBOARD_HEIGHTS: Array[int] = [420, 700, 1000, 1100]


func _check_keyboard_scrolls_the_focused_field_above_it() -> void:
	OS.set_environment("ESCAPE_TOURS_SERVER", "ws://127.0.0.1:1")
	var root := get_tree().root as Window
	var window_was := root.size
	root.size = PHONE_SHAPE
	for _frame in range(4):
		await get_tree().process_frame

	App.open_settings()
	var settings := Router.current_screen() as ScreenBase
	if settings == null:
		checks.check("settings opens for the keyboard check", false, Router.load_error)
		_finish_keyboard_check(root, window_was)
		return

	var scroll := _settings_scroll(settings)
	var field := settings.get("name_field") as LineEdit
	var low_field := settings.get("relay_field") as LineEdit
	checks.check("settings exposes a text field to focus", field != null, str(field))
	if field == null:
		_finish_keyboard_check(root, window_was)
		return

	# Nothing on this machine has an on-screen keyboard, so nothing may be invented for it: a
	# focused field stays exactly where it was put. Without this half the fallback would quietly
	# become a scroll on every desktop the app runs on.
	field.grab_focus()
	for _frame in range(20):
		await get_tree().process_frame
	checks.check(
		"a platform with no on-screen keyboard scrolls nothing for a focused field",
		scroll.scroll_vertical == 0,
		"scroll_vertical %d" % scroll.scroll_vertical
	)

	# The same screen again as a phone, with the keyboard height stated rather than guessed.
	for height: int in KEYBOARD_HEIGHTS:
		ScreenBase.forced_keyboard_height = height
		var line := float(get_viewport().get_visible_rect().size.y) - float(height)
		if low_field != null:
			low_field.grab_focus()
			for _frame in range(40):
				await get_tree().process_frame
			var bottom := low_field.get_global_rect().end.y
			checks.check(
				"the relay field clears a %d px keyboard on a %s phone" % [height, PHONE_SHAPE],
				bottom <= line,
				"field bottom %.0f vs keyboard top %.0f (scroll %d, viewport %.0f)" % [
					bottom, line, scroll.scroll_vertical,
					get_viewport().get_visible_rect().size.y,
				]
			)
			checks.check(
				"...and it was lifted for real, not left under it",
				scroll.scroll_vertical > 0,
				"scroll_vertical %d" % scroll.scroll_vertical
			)

		field.grab_focus()
		for _frame in range(20):
			await get_tree().process_frame
		var top_bottom := field.get_global_rect().end.y
		checks.check(
			"the name field clears a %d px keyboard too" % height,
			top_bottom <= line,
			"field bottom %.0f vs keyboard top %.0f" % [top_bottom, line]
		)

	if low_field == null:
		checks.check("note: dev tools off, so only the top field was proven", true, "")

	_finish_keyboard_check(root, window_was)


func _finish_keyboard_check(root: Window, window_was: Vector2i) -> void:
	ScreenBase.forced_keyboard_height = 0
	OS.set_environment("ESCAPE_TOURS_SERVER", "")
	var focused := get_viewport().gui_get_focus_owner()
	if focused != null:
		focused.release_focus()
	# Leave the window, and the app, as the checks that run after this one expect to find them.
	root.size = window_was
	App.enter_menu()


func _settings_scroll(screen: ScreenBase) -> ScrollContainer:
	for child in screen.content.get_children():
		if child is ScrollContainer:
			return child as ScrollContainer
	# The scroll container is the screen's own; reach it through the skeleton the base built.
	return screen._scroll_container


func _check_play_screen() -> void:
	var started: Dictionary = Session.start_solo(STORY_ID)
	checks.check("a story can be started for the screen checks", bool(started["ok"]), String(started["reason"]))
	if not bool(started["ok"]):
		return

	App.open_play()
	var screen := _expect_screen("play screen opens", "PlayScreen")
	if screen == null:
		return

	checks.check("play screen carries the HUD", screen.get("hud") is Hud, str(screen.get("hud")))
	# The HUD root must be a container: a bare Control never lays out its children, which once
	# collapsed the whole play strip to one character per line on the phone (OI-31).
	checks.check("the HUD root is a container, so the strip lays out", screen.get("hud") is Container, str(screen.get("hud")))
	checks.check("...and the puzzle host too", screen.get("puzzle_host") is Container, str(screen.get("puzzle_host")))
	checks.check("play screen carries a puzzle host", screen.get("puzzle_host") is PuzzleHost, str(screen.get("puzzle_host")))
	var objective := String(screen.get("objective_label").text)
	checks.check("play screen shows the first step's text", not objective.is_empty(), objective)

	checks.check("the first back press during play asks before leaving", App.handle_back(), App.state_name())
	var play := Router.current_screen() as ScreenBase
	var play_feedback := "" if play == null else play.feedback_label.text
	checks.check("play explains what the second press will do", not play_feedback.is_empty(), play_feedback)
	_expect_screen("play screen is still open after one back press", "PlayScreen")
	checks.check("the second back press leaves the story", App.handle_back(), App.state_name())
	_expect_screen("leaving play lands on the screen that opened it", "Lobby")
	checks.check("leaving a story mid-way saved it for resume", SaveStore.has_save(STORY_ID), str(SaveStore.saved_story_ids()))
	# A real back stack: each press unwinds one level, and only the menu - the root - asks to quit.
	checks.check("back from the lobby lands on the screen that opened it", App.handle_back(), App.state_name())
	_expect_screen("join screen after the lobby", "JoinGame")
	checks.check("back from the join screen lands on the menu", App.handle_back(), App.state_name())
	_expect_screen("menu after unwinding the group screens", "MainMenu")
	checks.check("back at the menu after play is a request to quit", not App.handle_back(), App.state_name())

	# The on-screen Back button must run the same confirmation as the back gesture, otherwise a tap
	# costs a group its place in a story while a swipe does not. Re-enter play to test it from clean.
	checks.check("play can be entered again", bool(Session.start_solo(STORY_ID).get("ok", false)), Session.last_problem)
	var second := Router.current_screen() as ScreenBase
	_expect_screen("play reopened for the Back button check", "PlayScreen")
	var button := second.back_button if second != null else null
	checks.check("play offers a Back button", button != null and button.visible, str(button != null and button.visible))
	if button != null:
		button.pressed.emit()
		var button_text := second.feedback_label.text
		checks.check("the Back button asks before leaving too", button_text == tr("GAME_BACK_CONFIRM"), button_text)
		_expect_screen("play survived the Back button press", "PlayScreen")
		button.pressed.emit()
		checks.check("the second Back button press leaves play", App.state_name() == "MENU", App.state_name())
		_expect_screen("menu after the Back button", "MainMenu")


func _check_complete_and_problem() -> void:
	# Reached through Router: App only routes there when a runtime finishes.
	var complete_path := _scene_path_containing("story_complete")
	checks.check("the complete screen is registered", not complete_path.is_empty(), str(App.SCENES))
	if not complete_path.is_empty():
		Router.replace(complete_path, {"story_id": STORY_ID})
		_expect_screen("story complete screen builds", "StoryComplete")

	App.report_problem("ui checks: a deliberate problem")
	_expect_screen("problem screen builds", "ProblemScreen")
	App.enter_menu()


## A group member whose phone cannot play the story the host started (ADR-0014, ADR-0015). Reached
## through the client's own story_event signal - the message a real relay would deliver - so this
## exercises Session's handling and the screens' reaction rather than a label on one screen.
func _check_group_refusal() -> void:
	if Session.client == null:
		checks.check("the group refusal check needs the Session room client", false)
		return

	Session.leave_play()
	App.open_lobby(STORY_ID)
	_expect_screen("lobby opens for the group refusal check", "Lobby")

	var seen_before := _team_lines.size()
	Session.client.story_event.emit(NetMsg.TYPE_STORY_UNAVAILABLE, {
		"story_id": STORY_ID,
		"reason": "story needs app version 9.9.9; this app is %s" % AppVersion.current(),
		"by": 0,
	})
	var announced := ""
	for index in range(seen_before, _team_lines.size()):
		announced = String(_team_lines[index])
	checks.check("a member that cannot play is visible to the rest of the room",
		announced.contains("9.9.9"), announced)
	checks.check("...and it is a translated sentence rather than a key or a literal",
		not announced.contains("TEAM_STORY_UNAVAILABLE"), announced)

	Session.client.story_event.emit(NetMsg.TYPE_GAME_STARTED, {
		"story_id": "not_a_story",
		"story_state": {"step_id": "brief"},
	})
	# report_load_failure defers the screen switch on purpose, so give it the frames it asked for.
	await get_tree().process_frame
	await get_tree().process_frame

	checks.check_eq("the member lands on the problem screen instead of a story", App.state_name(), "ERROR")
	_expect_screen("the refused group story opened the problem screen", "ProblemScreen")
	checks.check("...and the reason reached the screen that shows it", App.message.contains("not_a_story"), App.message)
	var screen := Router.current_screen() as ScreenBase
	var shown := "" if screen == null else screen.status_label.text
	checks.check("...and the problem screen keeps its own status line", shown.contains(tr("PROBLEM_STATUS")), shown)
	checks.check("...and no half-built play screen was left behind", Session.runtime == null, str(Session.runtime))
	checks.check("...and the session is not pretending to be playing", Session.current_step() == null,
		str(Session.current_step()))
	App.enter_menu()


func _collect_team(text: String) -> void:
	_team_lines.append(text)


## What a refusal offers the player instead of a dead end (ADR-0014, OI-30). The decision itself is
## made by `Session._refusal` and proven where a real downloadable entry exists
## (`tests/download_checks.gd`); what is proven here is that each kind arrives on the problem screen as
## something the player can read or press.
func _check_refusal_offers() -> void:
	var cases: Array[Dictionary] = [
		{"kind": Session.REFUSAL_APP_VERSION, "story_id": STORY_ID},
		{"kind": Session.REFUSAL_DOWNLOAD, "story_id": STORY_ID},
		{"kind": Session.REFUSAL_CATALOG, "story_id": STORY_ID},
	]
	for case: Dictionary in cases:
		var kind := String(case["kind"])
		var story_id := String(case["story_id"])
		App.report_problem("ui checks: a %s refusal" % kind, {"story_id": story_id, "kind": kind})
		var screen := _expect_screen("the problem screen opens for a %s refusal" % kind, "ProblemScreen")
		if screen == null:
			continue
		var texts := _screen_texts(screen)
		var joined := " | ".join(texts)
		checks.check("a %s refusal is explained in words a player can read" % kind,
			not _looks_like_untranslated_key(joined), joined)
		var offers_download := joined.contains(tr("PROBLEM_DOWNLOAD") % Catalog.title_for(story_id))
		match kind:
			Session.REFUSAL_APP_VERSION:
				checks.check("an app-version refusal says which app this is and what to do",
					joined.contains(AppVersion.current()) and joined.contains("Update the app"), joined)
				checks.check("...and does not offer a download that would only be refused again",
					not offers_download, joined)
			Session.REFUSAL_DOWNLOAD:
				checks.check("a missing story the catalog can supply is offered as a download",
					offers_download, joined)
				checks.check("...naming the story it would fetch",
					joined.contains(Catalog.title_for(story_id)), joined)
			Session.REFUSAL_CATALOG:
				checks.check("a story this relay does not carry says so, and where to ask",
					joined.contains("catalog"), joined)
				checks.check("...without pretending a download is possible", not offers_download, joined)
		App.enter_menu()


## Every label and button the screen built, so a check can ask what a player would actually see.
func _screen_texts(screen: ScreenBase) -> PackedStringArray:
	var texts: PackedStringArray = []
	var queue: Array[Node] = [screen.content]
	while not queue.is_empty():
		var node: Node = queue.pop_back()
		if node is Label:
			texts.append((node as Label).text)
		elif node is Button:
			texts.append((node as Button).text)
		for child in node.get_children():
			queue.append(child)
	texts.append(screen.feedback_label.text)
	texts.append(screen.status_label.text)
	return texts


## The room handed the right to move the group over (ADR-0015): a group has to be able to see it. The
## app's half is a line on the feed a playing group is watching, and a lobby that says who its members
## are waiting on. Emitted through the client's own signal, which is what a real relay would deliver.
func _check_group_host_handover() -> void:
	if Session.client == null:
		checks.check("the host handover check needs the Session room client", false)
		return

	var opened := Session.start_solo(STORY_ID)
	checks.check("a story is open so the group feed exists", bool(opened["ok"]), String(opened["reason"]))
	App.open_play()
	var screen := _expect_screen("play screen opens for the handover check", "PlayScreen")
	if screen == null:
		return

	var before := _team_lines.size()
	Session.client.host_changed.emit({
		"host_peer_id": 77,
		"name": "Bo",
		"reason": RoomSnapshot.CHANGE_STALLED,
		"i_am_new_host": false,
	})
	var line := "" if _team_lines.size() == before else String(_team_lines[_team_lines.size() - 1])
	checks.check("a handover says who moves the group now", line.contains("Bo"), line)
	checks.check("...and why it happened", line.contains("stopped answering"), line)
	checks.check("...as a sentence rather than a key", not line.contains("GROUP_HOST_"), line)
	var feed_label := screen.get("team_feed_label") as Label
	var feed := "" if feed_label == null else feed_label.text
	checks.check("...on the feed a playing group is watching", feed.contains("Bo"), feed)

	Session.client.host_changed.emit({
		"host_peer_id": 78,
		"name": "Ann",
		"reason": RoomSnapshot.CHANGE_LEFT,
		"i_am_new_host": true,
	})
	var mine := String(_team_lines[_team_lines.size() - 1])
	checks.check("a phone handed the role says so about itself", mine.contains("You are now the host"), mine)

	Session.leave_play()
	App.enter_menu()

	var snapshot := RoomSnapshot.new()
	snapshot.code = "ABCDE2"
	snapshot.story_id = STORY_ID
	snapshot.my_id = 78
	snapshot.host_peer_id = 77
	snapshot.started = true
	snapshot.host_change_reason = RoomSnapshot.CHANGE_STALLED
	snapshot.upsert_member(77, "Bo")
	snapshot.upsert_member(78, "Ann")
	snapshot.note_refusal(77, "story needs app version 9.9.9; this app is 0.2.0")
	Session.client.snapshot = snapshot
	App.open_lobby(STORY_ID)
	var lobby := _expect_screen("lobby opens for the handover check", "Lobby")
	if lobby == null:
		Session.client.snapshot = null
		return
	var member_list := lobby.get("member_list") as VBoxContainer
	var members := ""
	if member_list != null:
		for child in member_list.get_children():
			members += String((child as Label).text) + "\n"
	checks.check("the lobby marks the host in the member list",
		members.contains("Bo") and members.contains(tr("LOBBY_HOST")), members)
	var waiting := String(lobby.status_label.text)
	checks.check("...and says who a member is waiting on", waiting.contains("Bo"), waiting)
	var refused := false
	if member_list != null:
		for child in member_list.get_children():
			var row := String((child as Label).text)
			if row.contains("Bo") and row.contains(tr("LOBBY_CANNOT_PLAY")):
				refused = true
	checks.check("a member that cannot play the room's story is visible in the member list",
		refused, members)
	Session.client.snapshot = null
	App.enter_menu()


## OI-07: a relay that drops is something the screens say, not something they end the game for. The
## transport's own dialling is proven over real WebSockets by tools/net_smoke.sh; what is proven here is
## what a player is shown while it happens, and what they are told when it stops.
func _check_reconnecting_is_not_a_dead_end() -> void:
	if Session.client == null:
		checks.check("the reconnect check needs the Session room client", false)
		return

	var opened := Session.start_solo(STORY_ID)
	checks.check("a story is open so a drop has somewhere to show", bool(opened["ok"]), String(opened["reason"]))
	App.open_play()
	var screen := _expect_screen("play screen opens for the drop check", "PlayScreen")
	if screen == null:
		return
	var hud := screen.get("hud") as Hud
	if hud == null:
		checks.check("the play screen has a hud to carry a connection state", false)
		return
	hud.apply_team(PackedStringArray(["Ann", "Bo"]), "ABCDE2")

	Session.client.reconnecting.emit(2, 6, 4.0, "relay connection lost")
	var team := String(hud.team_label.text)
	checks.check("a playing phone says it is reconnecting", team.contains("Reconnecting"), team)
	checks.check("...with the attempt number, so the wait has an end", team.contains("2 of 6"), team)
	checks.check("...and the group stays on its story instead of being sent to a problem screen",
		App.state_name() == "PLAY", App.state_name())

	Session.client.connection_changed.emit(true, "")
	var restored := String(hud.team_label.text)
	checks.check("a phone that got its room back stops saying it is reconnecting",
		not restored.contains("Reconnecting") and restored.contains("Ann"), restored)

	# The other half of the same promise: when the trying stops, the player is told, in the words the
	# policy chose rather than a second "connection lost".
	Session.client.connection_changed.emit(false, "relay connection lost (stopped trying after 6 attempts over 47 s)")
	var problem := _expect_screen("a relay this phone gave up on reaches the player", "ProblemScreen")
	if problem != null:
		var shown := ""
		for child in problem.content.get_children():
			if child is Label:
				shown += String((child as Label).text) + "\n"
		checks.check("...and says how many tries it took", shown.contains("6 attempts"), shown)

	Session.leave_play()
	App.enter_menu()
	# Nothing on disk for a re-hosted room to resume from, so this stays the plain restart case: the lobby
	# says which code died and which is live, and `Session._resume_recreated_room()` has nothing to add.
	# Where there is something to resume from is `_check_a_recreated_room_keeps_its_step()` (OI-32).
	SaveStore.clear_save(STORY_ID)

	var snapshot := RoomSnapshot.new()
	snapshot.code = "ABCDE2"
	snapshot.story_id = STORY_ID
	snapshot.my_id = 78
	snapshot.host_peer_id = 78
	snapshot.started = true
	snapshot.upsert_member(78, "Ann")
	Session.client.snapshot = snapshot
	App.open_lobby(STORY_ID)
	var lobby := _expect_screen("lobby opens for the reconnect check", "Lobby")
	if lobby != null:
		Session.client.reconnecting.emit(1, 6, 1.0, "relay connection lost")
		var status := String(lobby.status_label.text)
		checks.check("a lobby says it is reconnecting instead of showing an empty room",
			status.contains("Reconnecting"), status)
		checks.check("...and keeps the code the group is sharing out loud on screen",
			String(lobby.code_label.text).contains("ABC"), String(lobby.code_label.text))

		snapshot.code = "ZZZ333"
		Session.client.room_renewed.emit({
			"kind": "recreated",
			"old_code": "ABCDE2",
			"code": "ZZZ333",
			"story_id": STORY_ID,
			"i_am_host": true,
		})
		var feedback := String(lobby.feedback_label.text)
		checks.check("a room that had to be started again says so", feedback.contains("new room"), feedback)
		checks.check("...naming the code that is dead and the one that is live",
			feedback.contains("ABC") and feedback.contains("ZZZ"), feedback)
		checks.check("...while the lobby shows the live code",
			String(lobby.code_label.text).contains("ZZZ"), String(lobby.code_label.text))

	Session.client.snapshot = null
	App.enter_menu()


## OI-31: when the dialling stops, the room has to be something the player can press. The policy's own
## sentence says how many tries it spent - it does not offer a way back, and "ask whoever started the room
## for a new code" is only a way back once a screen can act on it.
func _check_a_gave_up_room_offers_a_way_back() -> void:
	if Session.client == null:
		checks.check("the room offer check needs the Session room client", false)
		return

	const remembered_code := "ABCDE2"
	const give_up_text := "relay connection lost (stopped trying after 6 attempts over 47 s)"
	const relay_refusal := "no room with code ABC-DE2"

	# The rule `_check_host_screen` already uses: a port that refuses, so this check never depends on a
	# relay running and never writes a relay address into the player's own settings.
	OS.set_environment("ESCAPE_TOURS_SERVER", "ws://127.0.0.1:1")

	var opened := Session.start_solo(STORY_ID)
	checks.check("a story is open so a lost room has somewhere to happen", bool(opened["ok"]), String(opened["reason"]))
	App.open_play()
	if _expect_screen("play screen opens for the room offer check", "PlayScreen") == null:
		OS.set_environment("ESCAPE_TOURS_SERVER", "")
		return

	# A phone wants a room it is not in: the remembered room, exactly as `SessionClient` keeps it across a
	# give-up (ADR-0016). This is the room version of `last_refusal` - a kind a screen acts on (OI-30).
	Session.client._wanted_room = {
		"code": remembered_code,
		"name": "Ann",
		"story_id": STORY_ID,
		"app_version": App.app_version(),
		"was_host": true,
	}
	Session.client.connection_changed.emit(false, give_up_text)

	var problem := _expect_screen("a phone that gave up on its room reaches the problem screen", "ProblemScreen")
	if problem != null:
		var shown := " | ".join(_screen_texts(problem))
		var retry_text := tr("PROBLEM_ROOM_RETRY") % RoomCode.for_display(remembered_code)
		checks.check("a phone that gave up on a room is offered the room again", shown.contains(retry_text), shown)
		checks.check("...naming the code it remembers",
			shown.contains(RoomCode.for_display(remembered_code)), shown)
		checks.check("...replacing the story reload, which cannot fix a room",
			not shown.contains(tr("PROBLEM_RETRY")), shown)
		checks.check("...and saying it is the room that is out of reach",
			shown.contains(tr("PROBLEM_STATUS_ROOM")), shown)
		checks.check("...still carrying what the policy actually said", shown.contains("6 attempts"), shown)

		var room_button := _button_with_text(problem, retry_text)
		if room_button == null:
			checks.check("the room offer is a button a player can press", false, shown)
		else:
			# The dial itself is what `tools/net_smoke.sh` scenarios 2 and 3 prove over a real socket. What
			# this proves is the routing: a phone waiting on a relay goes to the screen that says so.
			room_button.pressed.emit()
			checks.check("pressing it asks for the room again and lands where waiting happens",
				App.state_name() == "LOBBY", App.state_name())
			checks.check("...for the room's story rather than whatever was open before",
				App.selected_story_id == STORY_ID, App.selected_story_id)


	# The member's half. `room_renewed` "gone" is what `SessionClient` emits when the relay answers a
	# re-join with "no room with code ...", and a member may not start a room it did not start (ADR-0016):
	# its only way back into a group is a code somebody has just read out.
	Session.client._wanted_room["was_host"] = false
	Session.client.room_renewed.emit({"kind": "gone", "code": remembered_code, "reason": relay_refusal})
	var member_screen := _expect_screen("a member whose room is gone reaches a screen it can act on", "ProblemScreen")
	if member_screen != null:
		var member_shown := " | ".join(_screen_texts(member_screen))
		checks.check("a member whose room is gone is told the room is gone",
			member_shown.contains(tr("NET_ROOM_GONE") % RoomCode.for_display(remembered_code)), member_shown)
		checks.check("...and offered the place where a new code can be typed in",
			member_shown.contains(tr("PROBLEM_ROOM_JOIN")), member_shown)
		checks.check("...not offered a room it is not allowed to start",
			not member_shown.contains(tr("PROBLEM_ROOM_RETRY") % RoomCode.for_display(remembered_code)), member_shown)
		checks.check("...with what the relay said kept reachable for support",
			member_shown.contains(relay_refusal), member_shown)
		var join_button := _button_with_text(member_screen, tr("PROBLEM_ROOM_JOIN"))
		if join_button == null:
			checks.check("the join offer is a button a player can press", false, member_shown)
		else:
			join_button.pressed.emit()
			var join_screen := _expect_screen("the join offer opens the join screen", "JoinGame")
			if join_screen != null:
				var code_field := join_screen.get("code_field") as LineEdit
				checks.check("...with the code field empty, because this phone cannot invent the new code",
					code_field != null and String(code_field.text).is_empty(), str(code_field))

	# The offers belong to a lost room and to nothing else: a refused story still gets its own way out.
	App.report_problem("ui checks: a refusal with no room behind it", {
		"story_id": STORY_ID, "kind": Session.REFUSAL_CATALOG,
	})
	var refusal := _expect_screen("a story refusal still opens the problem screen", "ProblemScreen")
	if refusal != null:
		var refusal_shown := " | ".join(_screen_texts(refusal))
		checks.check("a story refusal is not dressed up as a room problem",
			not refusal_shown.contains(tr("PROBLEM_ROOM_JOIN"))
			and not refusal_shown.contains(tr("PROBLEM_ROOM_RETRY")), refusal_shown)
		checks.check("...and keeps the retry that does fix it", refusal_shown.contains(tr("PROBLEM_RETRY")), refusal_shown)

	# With nothing remembered there is nothing to press, and the app says that instead of dialling at
	# nothing (OI-31).
	Session.client._wanted_room.clear()
	var refused := Session.retry_room()
	checks.check("with no remembered room the app refuses rather than dialling at nothing",
		not bool(refused["ok"]), String(refused.get("reason", "")))

	Session.leave_play()
	Session.client.leave_room()
	Net.disconnect_from_server("ui checks: room offer check finished")
	App.enter_menu()
	OS.set_environment("ESCAPE_TOURS_SERVER", "")


## Every button the screen built, so a check can press the one it expects a player to press.
func _button_with_text(screen: ScreenBase, text: String) -> Button:
	var queue: Array[Node] = [screen.content]
	while not queue.is_empty():
		var node: Node = queue.pop_back()
		if node is Button and String((node as Button).text) == text:
			return node as Button
		for child in node.get_children():
			queue.append(child)
	return null


func _scene_path_containing(fragment: String) -> String:
	for key: Variant in App.SCENES:
		var path := String(App.SCENES[key])
		if path.contains(fragment):
			return path
	return ""


## The reported bug: opening the hosting screen and pressing Create.
func _check_host_screen() -> void:
	var stored_name := Settings.player_name()
	# Point the client at a port that refuses, so this check never depends on a relay running
	# and never writes a relay address into the player's own settings.
	OS.set_environment("ESCAPE_TOURS_SERVER", "ws://127.0.0.1:1")

	var screen := App.create_game() as ScreenBase
	if screen == null:
		checks.check("the hosting screen loads when App routes to it", false, Router.load_error)
		OS.set_environment("ESCAPE_TOURS_SERVER", "")
		return
	checks.check("the hosting screen loads when App routes to it", true, "")

	var name_field := screen.get("name_field") as LineEdit
	var story_field := screen.get("story_field") as LineEdit
	var create_button := screen.get("create_button") as Button
	if name_field == null or story_field == null or create_button == null:
		checks.check(
			"hosting screen exposes its name field, story field and Create button",
			false,
			"%s / %s / %s" % [str(name_field), str(story_field), str(create_button)]
		)
		OS.set_environment("ESCAPE_TOURS_SERVER", "")
		return
	checks.check("hosting screen exposes its name field, story field and Create button", true, "")

	# This is where the crash was: the name cleaning the Create button runs.
	name_field.text = "x".repeat(NAME_LIMIT * 3)
	checks.check_eq("a long player name is truncated rather than rejected", String(screen.call("_clean_name")), "x".repeat(NAME_LIMIT))
	name_field.text = ""
	checks.check_eq("an empty name falls back to the player name", String(screen.call("_clean_name")), DevConfig.player_name())

	story_field.text = STORY_ID
	create_button.pressed.emit()

	var feedback := String(screen.feedback_label.text)
	var status := String(screen.status_label.text)
	checks.check(
		"pressing Create answers the player instead of failing silently",
		not feedback.is_empty() or not status.is_empty(),
		"feedback='%s' status='%s'" % [feedback, status]
	)
	checks.check(
		"the hosting flow leaves no screen load error behind",
		Router.load_error.is_empty(),
		Router.load_error
	)
	checks.check(
		"the app is still on a known screen after the Create press",
		not Router.current_path().is_empty(),
		"%s (%s)" % [Router.current_path(), App.state_name()]
	)

	if Session.in_room():
		Session.leave_room()
	Net.disconnect_from_server("ui checks finished")
	OS.set_environment("ESCAPE_TOURS_SERVER", "")
	Settings.set_player_name(stored_name)


## Every registered puzzle type must build from real story data and produce an answer the
## story accepts. This is also where the keypad hint and the digit limit get exercised.
func _check_puzzle_views() -> void:
	var loaded: Dictionary = Session.load_story(STORY_ID)
	checks.check("the bundled story is available for the puzzle checks", bool(loaded["ok"]), String(loaded["reason"]))
	if not bool(loaded["ok"]):
		return
	var story: Story = loaded["story"]

	var host := PuzzleHost.new()
	container.add_child(host)

	for kind: String in PuzzleRegistry.kinds():
		var step := _first_puzzle_step(story, kind)
		if step == null:
			print("note  [ui] no step in '%s' uses puzzle type '%s'" % [STORY_ID, kind])
			continue

		host.show_step(step)
		var view := host.current_view as PuzzleBase
		if view == null:
			var reason := host.fallback_label.text if host.fallback_label != null else "no view and no explanation"
			checks.check("puzzle '%s' builds its view" % kind, false, reason)
			continue

		checks.check("puzzle '%s' builds its view" % kind, true, "")
		checks.check("puzzle '%s' was given its step" % kind, view.step == step, "%s vs %s" % [str(view.step), step.id])
		checks.check("puzzle '%s' shows its prompt" % kind, not view.prompt_label.text.is_empty(), view.prompt_label.text)
		_check_puzzle_answer(kind, step, view)

	var typo := StoryStep.new()
	typo.id = "check_step"
	typo.kind = StoryStep.KIND_PUZZLE
	typo.puzzle_type = "not_a_real_puzzle_type"
	host.show_step(typo)
	checks.check(
		"an unknown puzzle type explains itself instead of showing a blank panel",
		host.current_view == null and host.fallback_label != null,
		"view=%s fallback=%s" % [str(host.current_view), str(host.fallback_label)]
	)
	host.queue_free()


func _check_puzzle_answer(kind: String, step: StoryStep, view: PuzzleBase) -> void:
	if kind == "count_entry":
		view.input_field.text = ""
		for digit in range(0, 9):
			view.call("_on_digit", str(digit))
		checks.check_eq(
			"count keypad stops at the puzzle's own digit limit",
			String(view.input_field.text).length(),
			view.input_field.max_length
		)
		if ClassDB.class_has_integer_constant("LineEdit", "KEYBOARD_TYPE_NUMBER"):
			var wanted := int(ClassDB.class_get_integer_constant("LineEdit", "KEYBOARD_TYPE_NUMBER"))
			checks.check_eq(
				"count keypad asks the platform for a numeric keyboard",
				int(view.input_field.get_virtual_keyboard_type()),
				wanted
			)

	var expected: Variant = step.verify.get("expected", null)
	view.input_field.text = str(expected)
	var answer: Variant = view.call("read_answer")
	var result: Dictionary = AnswerChecker.check(step, answer)
	checks.check(
		"puzzle '%s' produces an answer the story accepts" % kind,
		bool(result["ok"]),
		"answer=%s method=%s" % [str(answer), String(step.verify.get("method", ""))]
	)


func _first_puzzle_step(story: Story, kind: String) -> StoryStep:
	for chapter: StoryChapter in story.chapters:
		for step_id: String in chapter.step_ids:
			var step: StoryStep = story.step(step_id)
			if step != null and step.is_puzzle() and step.puzzle_type == kind:
				return step
	return null


## OI-02's PC half: the play screen's debug panel is what location gameplay is played with on a laptop.
## Proven here is the panel as a player-facing widget - that it is built in a dev run, that opening it
## leaves the group on its step, that its buttons move the position a gate measures, and that it stops
## pretending when the device is answering GPS itself. The provider and parser behaviour behind it is
## proven in the engine checks.
func _check_debug_panel() -> void:
	if not DevConfig.is_enabled():
		checks.check("the debug panel check needs developer tools", false, DevConfig.describe())
		return

	var opened := Session.start_solo(STORY_ID)
	checks.check("a story is open for the debug panel check", bool(opened["ok"]), String(opened["reason"]))
	Sensors.dev_set_position(55.70, 12.57, 0.0)
	App.open_play()
	var screen := _expect_screen("play screen opens for the debug panel check", "PlayScreen")
	if screen == null:
		return
	var panel := screen.get("debug_panel") as SensorDebugPanel
	checks.check("the play screen carries a sensor debug panel in a dev build", panel != null, str(screen.get("debug_panel")))
	if panel == null:
		return
	var house_name := TargetRegistry.label("custom_house")

	# The panel is a widget inside the play screen rather than a screen of its own, so opening it must
	# not move the group out of the step it is standing on (ADR-0005).
	checks.check("the panel starts closed so the objective stays the focus", not panel.is_expanded(), panel.readout_text())
	panel.toggle_button.pressed.emit()
	checks.check("...and opens without leaving the story", App.state_name() == "PLAY", App.state_name())
	checks.check("...showing where the simulated phone is standing",
		panel.readout_text().contains(tr("DEBUG_POSITION").split("%")[0]), panel.readout_text())
	checks.check("...and the coordinates it is standing at", panel.latitude_field.text.contains("55.7"), panel.latitude_field.text)

	# Walk onto the gated step the way a player does, by pressing Continue. The gate refuses it, which
	# is the situation a tester on a laptop is actually in: the group is standing on a step whose gate
	# is closed because the simulated phone is nowhere near the place.
	var continue_button := screen.get("continue_button") as Button
	checks.check("the play screen offers Continue on a narrative step",
		continue_button != null and continue_button.visible, str(continue_button))
	if continue_button != null:
		continue_button.pressed.emit()
	checks.check_eq("the group stands on the step gated on a place", Session.current_step().id, "walk_over")
	var gate_panel := screen.get("gate_panel") as Control
	var gate_line := String(screen.get("gate_label").text)
	checks.check("...refused while the simulated phone is 1 km away, and said on screen",
		gate_panel != null and gate_panel.visible and gate_line.contains(house_name), gate_line)
	checks.check("...naming the distance the group still has to walk", gate_line.contains("1.0 km"), gate_line)
	var panel_gate := panel.gate_text()
	checks.check("the debug panel reports the same gate the player is shown",
		panel_gate.contains(house_name) and panel_gate.contains("1.0 km"), panel_gate)
	checks.check("...in words rather than a raw key", not _looks_like_untranslated_key(panel_gate), panel_gate)

	# Nudging is metres, not degrees: 100 m has to move the phone 100 m east and not 11 km north.
	panel.step_options.selected = 2
	var before := Sensors.current_location()
	var moved := panel.nudge(0.0, 100.0)
	var after := Sensors.current_location()
	var walked_m := GeoMath.distance_m(
		float(before["latitude"]), float(before["longitude"]),
		float(after["latitude"]), float(after["longitude"]))
	checks.check("nudging 100 m east moves the simulated phone 100 m",
		moved and absf(walked_m - 100.0) < 2.0, "got %f m" % walked_m)
	var north_m := float(after["latitude"]) - float(before["latitude"])
	var east_degrees := float(after["longitude"]) - float(before["longitude"])
	checks.check("...east rather than 11 km per metre",
		absf(north_m) < 0.00002 and east_degrees > 0.0 and east_degrees < 0.003,
		"dlat=%f dlon=%f" % [north_m, east_degrees])

	# The "stand at" buttons come from the loaded story, so a dev aid cannot know one story's places.
	var offered: PackedStringArray = panel.target_ids_offered()
	checks.check("the panel offers the places this story names", offered.has("custom_house"), str(offered))
	var stand_button: Button = null
	for child: Node in panel.targets_box.get_children():
		var candidate := child as Button
		if candidate != null and candidate.text.contains(house_name):
			stand_button = candidate
	checks.check("...as a button naming the place", stand_button != null, panel.gate_text())
	if stand_button != null:
		stand_button.pressed.emit()
	checks.check("standing at the place opens the step's gate",
		bool(Sensors.inside_radius("custom_house", 60.0)["ok"]), Sensors.summary())
	checks.check("...and the panel says the gate is open rather than a distance to walk",
		panel.gate_text().contains(tr("DEBUG_AT_TARGET").split(" - ")[1]), panel.gate_text())

	# A mistyped coordinate is refused on the spot, with the text the tester typed back at them.
	panel.latitude_field.text = "not a latitude"
	panel.move_button.pressed.emit()
	checks.check("a mistyped coordinate is refused rather than guessed",
		panel.feedback_label.visible and panel.feedback_label.text.contains("not a latitude"), panel.feedback_label.text)
	checks.check("...and the phone stays where it was",
		bool(Sensors.inside_radius("custom_house", 60.0)["ok"]), Sensors.summary())

	# No fix is the state a story's authored fallback exists for, so it has to reach the gate.
	panel.fix_toggle.set_pressed(true)
	var starved := Sensors.inside_radius("custom_house", 60.0)
	checks.check("switching the simulated fix off closes the gate rather than leaving it open",
		not bool(starved["available"]), str(starved))
	checks.check("...and the panel says the phone has no fix",
		panel.readout_text().contains(tr("DEBUG_NO_FIX")), panel.readout_text())
	panel.fix_toggle.set_pressed(false)
	checks.check("...and the gate can be measured again",
		bool(Sensors.inside_radius("custom_house", 60.0)["ok"]), Sensors.summary())

	# The step counter the same way, because `min_steps` is the other location question a story asks.
	panel.add_steps_button.pressed.emit()
	checks.check_eq("steps advance from the panel", int(Sensors.steps()["count"]), 100)
	panel.zero_steps_button.pressed.emit()
	checks.check_eq("...and can be put back to zero from it", int(Sensors.steps()["count"]), 0)

	# Remembering writes the file the next run reads, which is how a laptop keeps a position between
	# launches without a command line.
	panel.remember_button.pressed.emit()
	checks.check("remembering writes the debug sensor file", FileAccess.file_exists("user://dev_sensors.json"), panel.feedback_label.text)
	panel.forget_button.pressed.emit()
	checks.check("...and forgetting removes it", not FileAccess.file_exists("user://dev_sensors.json"), panel.feedback_label.text)

	# The honesty rule on the widget itself: on a device that answers GPS itself the controls are
	# disabled and the panel says what it cannot do, instead of leaving dead buttons to press
	# (guidelines §8). This is the state a phone with the simulated sensors switched off is in.
	Settings.set_value("use_mock_sensors", false)
	panel.refresh()
	checks.check("the panel says when it has nothing to move",
		panel.readout_text().contains(tr("DEBUG_DEVICE")), panel.readout_text())
	checks.check("...and disables the controls instead of leaving them looking live",
		panel.north_button.disabled and panel.move_button.disabled and not panel.latitude_field.editable,
		Sensors.summary())
	checks.check("...so a nudge does nothing", not panel.nudge(50.0, 0.0), Sensors.summary())
	if stand_button != null:
		stand_button.pressed.emit()
		checks.check("...and a standing button says so instead of moving nothing quietly",
			panel.feedback_label.text.contains(tr("DEBUG_DEVICE")), panel.feedback_label.text)
	Settings.set_value("use_mock_sensors", true)
	panel.refresh()
	checks.check("the controls come back with the simulated provider",
		not panel.north_button.disabled and panel.latitude_field.editable, Sensors.summary())

	Session.leave_play()
	App.enter_menu()


## OI-17: a save this build cannot read is something the player is told about. Reached through the menu's
## Resume button - the only place a player resumes a story - because the failure a player meets is a screen,
## not a return value.
func _check_an_unreadable_save_says_so() -> void:
	var path := SaveStore.save_path(STORY_ID)
	SaveStore.clear_save(STORY_ID)
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		checks.check("the broken-save check can write its corrupt save", false, path)
		return
	file.store_string("{ this was never JSON")
	file.close()

	App.enter_menu()
	var menu := _expect_screen("the menu builds for the broken-save check", "MainMenu")
	if menu == null:
		SaveStore.clear_save(STORY_ID)
		return
	var resume := _button_with_text(menu, tr("MENU_RESUME"))
	if resume == null:
		checks.check("an unreadable save is still listed, so the menu offers Resume",
			false, str(SaveStore.saved_story_ids()))
		SaveStore.clear_save(STORY_ID)
		return
	resume.pressed.emit()
	# `ScreenBase.report_load_failure()` defers the screen switch, so the frame has to pass for the routing
	# a player would actually get.
	await get_tree().process_frame

	var problem := _expect_screen("resuming an unreadable save reaches the problem screen", "ProblemScreen")
	if problem == null:
		SaveStore.clear_save(STORY_ID)
		return
	var shown := " | ".join(_screen_texts(problem))
	checks.check("the corrupt save is still on disk after the resume attempt", FileAccess.file_exists(path))
	checks.check("...with its contents unchanged, so nothing wrote a fresh start over it",
		FileAccess.get_file_as_string(path) == "{ this was never JSON", FileAccess.get_file_as_string(path))
	checks.check("...and no half-built runtime is left that would save over it",
		Session.runtime == null, str(Session.runtime))
	checks.check("the screen says it is the saved file that is the problem",
		shown.contains(tr("PROBLEM_STATUS_SAVE")), shown)
	checks.check("...naming the file it cannot read", shown.contains(path), shown)
	checks.check("...instead of promising the progress is safe",
		not shown.contains(tr("PROBLEM_HINT")), shown)
	var discard := _button_with_text(problem, tr("PROBLEM_DISCARD_SAVE"))
	if discard == null:
		checks.check("the unreadable save is offered as something to press", false, shown)
		SaveStore.clear_save(STORY_ID)
		return
	checks.check("the story reload is not offered for a save problem, because it cannot fix one",
		not shown.contains(tr("PROBLEM_RETRY")), shown)

	discard.pressed.emit()
	var play := _expect_screen("discarding it starts the story again from its first step", "PlayScreen")
	checks.check("the unreadable file is gone once the player pressed for it", not FileAccess.file_exists(path))
	if play != null:
		var objective := String(play.get("objective_label").text)
		checks.check("...and the story is standing on its first step", not objective.is_empty(), objective)
		Session.save_progress()
		var written := SaveStore.read_save(STORY_ID)
		checks.check("...on a save this build can write and read",
			SaveStore.has_save(STORY_ID) and bool(written["ok"]), str(written))

	Session.leave_play()
	SaveStore.clear_save(STORY_ID)


## OI-32: a room that had to be started again is a new room, and a new room has no cursor - so a group whose
## relay restarted would be back at the first step of its story if nothing seeded it. The phone that re-hosts
## it seeds the room from its own progress: from the runtime it is standing on, or from the save on disk when
## nothing is standing anywhere. Reached through the client's own `room_renewed` signal, which is what a real
## relay produces; the same shape over real WebSockets - including a second phone walking into the re-hosted
## room and landing on that step - is `tools/net_smoke.sh` scenario 3.
func _check_a_recreated_room_keeps_its_step() -> void:
	if Session.client == null:
		checks.check("the recreated-room check needs the Session room client", false)
		return

	Session.leave_play()
	SaveStore.clear_save(STORY_ID)
	var opened := Session.start_solo(STORY_ID)
	if not bool(opened["ok"]):
		checks.check("the recreated-room check could open a story", false, String(opened["reason"]))
		return
	# Only the phone that started a room may start it again (ADR-0016), so this check has to be the host.
	Session.play_mode = "host"

	var first_step := String(Session.current_step().id)
	# The way a group gets there: past the first step, and past a step this simulated phone cannot measure by
	# confirming out loud - which is what the authored fallback is for.
	Session.advance_narrative()
	Session.confirm_presence()
	Session.advance_narrative()
	var reached := String(Session.current_step().id)
	checks.check("the relay goes while this phone is mid-story", reached != first_step, "%s -> %s" % [first_step, reached])
	var progress: Dictionary = Session.runtime.progress()
	var solved := int(progress.get("solved_count", 0))
	var total := int(progress.get("step_count", 0))
	checks.check("...with steps behind it that would be lost", solved > 0, "%d of %d" % [solved, total])

	# 1. The runtime survived the lost connection: a phone that kept running while the relay went away.
	var resumed_line := tr("NET_ROOM_RESUMED") % [RoomCode.for_display("ZZZ333"), solved, total]
	_put_this_phone_back_in_a_new_room()
	var since := _team_lines.size()
	Session.client.room_renewed.emit(_renewed_as_recreated())
	await get_tree().process_frame
	var play := _expect_screen("a re-hosted room goes back to its story", "PlayScreen")
	var standing := Session.current_step()
	checks.check_eq("...standing on the step it had reached, not on its first one",
		standing.id if standing != null else "<no step>", reached)
	var announced := _join_team_lines(since)
	checks.check("...and the group is told how far it got", announced.contains(resumed_line), announced)
	checks.check("...naming the new code it has to read out",
		announced.contains(RoomCode.for_display("ZZZ333")), announced)
	checks.check("...as a sentence rather than a key", not announced.contains("NET_ROOM_RESUMED"), announced)
	if play != null:
		var objective := String(play.get("objective_label").text)
		var opening_text := Session.text(String(Session.story.step(first_step).text_id))
		checks.check("...and the play screen is not showing the opening step any more",
			not opening_text.is_empty() and not objective.contains(opening_text),
			"%s | %s" % [objective, opening_text])

	# 2. The harder shape: this phone let go of its runtime on the way out, so the only thing left to resume
	#    a room from is the save it wrote. This is the case a phone that restarted has.
	Session.leave_play()
	checks.check("leaving play left the progress on disk", SaveStore.has_save(STORY_ID), str(Session.runtime))
	checks.check("...and nothing is playing any more", Session.runtime == null, str(Session.runtime))
	App.enter_menu()
	_put_this_phone_back_in_a_new_room()
	since = _team_lines.size()
	Session.client.room_renewed.emit(_renewed_as_recreated())
	await get_tree().process_frame
	_expect_screen("a room re-hosted with no runtime resumes from the save", "PlayScreen")
	standing = Session.current_step()
	checks.check_eq("the saved step is the step the room resumes on",
		standing.id if standing != null else "<no step>", reached)
	checks.check_eq("...carrying the steps that were solved",
		Session.runtime.solved_steps.size() if Session.runtime != null else -1, solved)
	checks.check("...and telling the group what it told the player the first time",
		_join_team_lines(since).contains(resumed_line), _join_team_lines(since))

	# 3. Nothing to resume: a room that had not started yet gets its lobby back, not a story it never had and
	#    not a line claiming progress this phone does not have.
	Session.leave_play()
	SaveStore.clear_save(STORY_ID)
	App.enter_menu()
	_put_this_phone_back_in_a_new_room()
	since = _team_lines.size()
	Session.client.room_renewed.emit(_renewed_as_recreated())
	await get_tree().process_frame
	checks.check("a room with no progress to resume is not given a story", Session.runtime == null, str(Session.runtime))
	checks.check("...and is not credited with progress it never made",
		not _join_team_lines(since).contains(tr("NET_ROOM_RESUMED") % [RoomCode.for_display("ZZZ333"), solved, total])
			and not _join_team_lines(since).contains("NET_ROOM_RESUME_FAILED"),
		_join_team_lines(since))
	checks.check_eq("...so the lobby and Start stay the way into the story", App.state_name(), "MENU")

	Session.client.snapshot = null
	Session.play_mode = "solo"
	Session.leave_play()
	SaveStore.clear_save(STORY_ID)
	App.enter_menu()


## The room a phone gets after restarting one the relay lost: a different code, the same story, this phone as
## host, and no cursor yet - which is the whole problem OI-32 is about (ADR-0017).
func _put_this_phone_back_in_a_new_room() -> void:
	var snapshot := RoomSnapshot.new()
	snapshot.code = "ZZZ333"
	snapshot.story_id = STORY_ID
	snapshot.my_id = 78
	snapshot.host_peer_id = 78
	snapshot.upsert_member(78, "Ann")
	snapshot.upsert_member(79, "Bo")
	Session.client.snapshot = snapshot


## The renewal `SessionClient` emits when the room this phone started is gone and it started it again (OI-07).
func _renewed_as_recreated() -> Dictionary:
	return {
		"kind": "recreated",
		"old_code": "ABCDE2",
		"code": "ZZZ333",
		"story_id": STORY_ID,
		"i_am_host": true,
	}


## The team feed since a given line, so a check can read only what the case it is testing said.
func _join_team_lines(since: int) -> String:
	var joined := ""
	for index in range(since, _team_lines.size()):
		joined += String(_team_lines[index]) + "\n"
	return joined


## OI-03: a permission is explained before this phone is asked for it, and a refusal is a playable state.
## Reached by putting the simulated phone in the state a real phone is in (`Sensors.dev_set_permission()`)
## and walking the screens a player would be shown. What the check is really asserting is the order: the
## sentence is on screen before anything has been asked of the phone.
func _check_a_permission_is_explained_before_it_is_asked() -> void:
	if not Sensors.dev_set_permission("gps", SensorProvider.Permission.UNDETERMINED):
		checks.check("the permission check needs the simulated provider answering gps", false, Sensors.summary())
		return

	Session.leave_play()
	App.enter_menu()
	var started := Session.start_solo(STORY_ID)
	if not bool(started["ok"]):
		checks.check("a location story can start for the permission check", false, String(started["reason"]))
		Sensors.dev_reset_permissions()
		return

	checks.check("nothing had been asked of the phone on the way to its first screen",
		Sensors.permission_state("gps") == SensorProvider.Permission.UNDETERMINED,
		PermissionFlow.status_key(Sensors.permission_state("gps")))
	var rationale := _expect_screen(
		"a location story on a phone that has never been asked gets the explanation first",
		"PermissionRationale")
	if rationale == null:
		Sensors.dev_reset_permissions()
		return
	var shown := " | ".join(_screen_texts(rationale))
	checks.check("the screen says what the permission is for",
		shown.contains(tr("PERMISSION_LOCATION_RATIONALE")), shown)
	checks.check("...names the permission and that it has not been asked yet",
		shown.contains(tr("PERMISSION_LOCATION")) and shown.contains(tr("PERMISSION_STATUS_NOT_ASKED")), shown)
	checks.check("...and the story is not being played behind it", App.state_name() != "PLAY", App.state_name())

	var ask := _button_with_text(rationale, tr("PERMISSION_ASK"))
	if ask == null:
		checks.check("the explanation offers the asking as something to press", false, shown)
		Sensors.dev_reset_permissions()
		return
	ask.pressed.emit()
	await get_tree().process_frame
	shown = " | ".join(_screen_texts(rationale))
	checks.check("pressing it is what asks the phone",
		Sensors.permission_state("gps") == SensorProvider.Permission.GRANTED,
		PermissionFlow.status_key(Sensors.permission_state("gps")))
	checks.check("...and the screen answers with what the phone said",
		shown.contains(tr("PERMISSION_GRANTED_FEEDBACK")) and shown.contains(tr("PERMISSION_STATUS_GRANTED")),
		shown)

	# A permission this phone already refused does not put the player back on an explanation screen every
	# time the story opens: the story opens, and a clue gated on a place falls back to being confirmed out
	# loud by the group (ADR-0008). The way back to the permission is Settings, which is the next case.
	Session.leave_play()
	App.enter_menu()
	App.forget_permission_explanations()
	Sensors.dev_set_permission("gps", SensorProvider.Permission.DENIED)
	checks.check("a refusal can be put on the simulated phone for the check",
		Sensors.permission_state("gps") == SensorProvider.Permission.DENIED,
		PermissionFlow.status_key(Sensors.permission_state("gps")))
	Session.start_solo(STORY_ID)
	_expect_screen("a phone that already refused is not put back on the explanation", "PlayScreen")
	checks.check("...and its story plays", Session.runtime != null, str(Session.runtime))
	Session.leave_play()
	App.enter_menu()

	# Settings is where a refusal is found again: the row says what the phone said, and offers the re-ask.
	App.open_settings()
	var settings := _expect_screen("settings opens for the permission re-ask", "Settings")
	if settings == null:
		Sensors.dev_reset_permissions()
		return
	var settings_text := " | ".join(_screen_texts(settings))
	checks.check("settings names the permission and what this phone said about it",
		settings_text.contains(tr("PERMISSION_LOCATION"))
			and settings_text.contains(tr("PERMISSION_STATUS_DENIED")), settings_text)
	var reask := _button_with_text(settings, tr("PERMISSION_REASK"))
	if reask == null:
		checks.check("a refusal is offered as something to ask about again", false, settings_text)
		Sensors.dev_reset_permissions()
		return
	reask.pressed.emit()
	settings_text = " | ".join(_screen_texts(settings))
	checks.check("asking again reaches the phone",
		Sensors.permission_state("gps") == SensorProvider.Permission.GRANTED,
		PermissionFlow.status_key(Sensors.permission_state("gps")))
	checks.check("...and the row says what it said now",
		settings_text.contains(tr("PERMISSION_STATUS_GRANTED")), settings_text)
	checks.check("...so nothing is offered for a permission that is already allowed",
		_button_with_text(settings, tr("PERMISSION_REASK")) == null, settings_text)

	# Back to the state a laptop is normally in, so a later check is not walking a phone that has been
	# told things about its permissions.
	Sensors.dev_reset_permissions()
	App.enter_menu()

	App.enter_menu()
