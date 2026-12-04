extends Node
## Which screen the app should be showing, and why (autoload name: `App`).
##
## Screens never call each other. They ask App to move to a state, App decides the legal
## transition and tells Router which scene that maps to. Session events (story started,
## story finished, connection lost) also drive App, so a group member's phone follows the
## group without the UI having to know about the relay.

enum State { BOOT, MENU, STORY_BROWSER, CREATE_GAME, JOIN_GAME, LOBBY, PLAY, SETTINGS, COMPLETE, ERROR, PERMISSIONS }

const SCENES: Dictionary = {
	State.MENU: "res://ui/screens/main_menu.tscn",
	State.STORY_BROWSER: "res://ui/screens/story_browser.tscn",
	State.CREATE_GAME: "res://ui/screens/create_game.tscn",
	State.JOIN_GAME: "res://ui/screens/join_game.tscn",
	State.LOBBY: "res://ui/screens/lobby.tscn",
	State.PLAY: "res://game/play/play_screen.tscn",
	State.SETTINGS: "res://ui/screens/settings.tscn",
	State.COMPLETE: "res://ui/screens/story_complete.tscn",
	State.ERROR: "res://ui/screens/problem.tscn",
	State.PERMISSIONS: "res://ui/screens/permissions.tscn",
}

## Forward transitions that form a hierarchy (OI-05): back from a child lands on the parent it was
## opened from, which is what the Android back gesture means to a player. A transition that is not
## listed here replaces the top of the stack as before; entering the menu always replaces the whole
## stack, because the menu is the root that makes back a request to quit. The permission gate is
## deliberately not a hierarchy step: it is a gate in front of a story, not a place a story hangs
## from, so back from play still lands on whatever opened the story.
const PUSH_FROM: Dictionary = {
	State.MENU: [State.STORY_BROWSER, State.CREATE_GAME, State.JOIN_GAME, State.SETTINGS],
	State.STORY_BROWSER: [State.PLAY],
	State.CREATE_GAME: [State.LOBBY],
	State.JOIN_GAME: [State.LOBBY],
	State.LOBBY: [State.PLAY],
}

var state: int = State.BOOT
var selected_story_id: String = ""
var message: String = ""
var boot_error: String = ""
## Which stories this run has explained a permission for. The explanation is what the OS prompt needs in
## front of it, not a gate on play, so it happens once per story per run rather than at every transition
## (ADR-0018, OI-03).
var _permissions_explained: Dictionary = {}


## What this build is, read from `application/config/version` in project.godot. Stories publish
## `min_app_version` and refuse to load on an app too old to play them (ADR-0015), so the version has
## to be reachable from the story layer and from the room handshake. A function rather than a constant
## because ProjectSettings is not a constant expression, and App is the last autoload: a var would let
## an earlier autoload read it before it exists.
static func app_version() -> String:
	return AppVersion.current()


func _ready() -> void:
	Session.story_started.connect(_on_story_started)
	Session.story_completed.connect(_on_story_completed)
	Session.connection_state.connect(_on_connection_state)
	Session.server_message.connect(_on_server_message)
	Session.room_renewed.connect(_on_room_renewed)


func bootstrap(container: Control) -> void:
	Router.bind_container(container)
	if not Router.is_bound():
		boot_error = Router.load_error
		return
	go(State.MENU)


func go(target: int, params: Dictionary = {}) -> Control:
	var path := String(SCENES.get(target, ""))
	if path.is_empty():
		Log.error("No screen registered for app state %s" % _state_name(target), "App")
		return null

	if target != State.PLAY and target != State.LOBBY:
		if not params.has("selected_story_id") and not selected_story_id.is_empty():
			params["selected_story_id"] = selected_story_id

	var screen := _open_for(state, target, path, params)
	state = target
	if screen == null:
		state = State.ERROR
		boot_error = Router.load_error
		if path != String(SCENES.get(State.ERROR, "")):
			Router.replace(String(SCENES[State.ERROR]), {"message": Router.load_error})
	return screen


## Which router operation a transition gets: push when the target is a declared child of where the
## player is standing, replace the whole stack when they are going home, replace the top otherwise.
func _open_for(from: int, target: int, path: String, params: Dictionary) -> Control:
	if target == State.MENU:
		return Router.replace_all(path, params)
	var children: Array = PUSH_FROM.get(from, [])
	if children.has(target):
		return Router.push(path, params)
	return Router.replace(path, params)

func enter_menu() -> Control:
	Session.leave_play()
	state = State.MENU
	return go(State.MENU)


func browse_stories() -> Control:
	return go(State.STORY_BROWSER)


func create_game() -> Control:
	return go(State.CREATE_GAME)


## `code` is prefilled when the app already knows one - a room this phone was told to rejoin, for
## instance. A code a group is still reading out loud arrives empty (OI-31).
func join_game(code: String = "") -> Control:
	return go(State.JOIN_GAME, {"code": code})


func open_lobby(story_id: String) -> Control:
	selected_story_id = story_id
	return go(State.LOBBY, {"story_id": story_id})


func open_settings() -> Control:
	return go(State.SETTINGS)


## Screens navigate through these helpers rather than through the state enum, so the
## screen scripts do not depend on how App stores its states.
func open_play() -> Control:
	if state == State.PLAY:
		return Router.current_screen()
	return _go_to_story()


## The screen a story belongs on: its play screen, unless the story needs a permission this phone has
## never been asked for. That explanation comes first, and it is marked as seen when it appears rather
## than when the player presses Continue: a player who walks away from it gets told once this run, not
## at every story opening, and a group that is already playing is never dropped back onto it (ADR-0018,
## OI-03).
func _go_to_story() -> Control:
	var story: Story = Session.story
	if story != null and not _permissions_explained.has(story.id):
		var pending := PermissionFlow.unasked_rows(story.manifest)
		if not pending.is_empty():
			_permissions_explained[story.id] = true
			return go(State.PERMISSIONS, {"story_id": story.id})
	return go(State.PLAY, {"story_id": selected_story_id})


## The seam `tests/ui_checks.gd` uses to walk the explain-before-asking flow more than once in a run.
## Nothing in the app calls it: a real run explains a story once, which is the point of the marker.
func forget_permission_explanations() -> void:
	_permissions_explained.clear()


func open_debug_report() -> Control:
	return go(State.ERROR, {
		"message": message if not message.is_empty() else "Recent log",
		"details": Log.dump(),
	})


func select_story(story_id: String) -> void:
	selected_story_id = story_id


## Android back / keyboard Escape. Returns false when the app should quit instead.
##
## The current screen gets first refusal, because it knows what leaving means for it: the play
## screen uses this to require a second press before abandoning a story. Then the router unwinds.
## Only the root screen returns false, which is what lets the back gesture end the session.
func handle_back() -> bool:
	var screen: Control = Router.current_screen()
	if screen != null and screen.has_method("on_back_request") and bool(screen.call("on_back_request")):
		return true

	if Router.can_go_back():
		Router.pop()
		state = _state_for_path(Router.current_path())
		return true

	if state == State.MENU:
		return false

	enter_menu()
	return true


func report_problem(text: String, details: Dictionary = {}) -> void:
	message = text
	# The details carry what the player can do about it (`kind`, `story_id`) - a refusal that only
	# states a reason leaves them with nothing to press (ADR-0014, OI-30).
	var params: Dictionary = {"message": text}
	params.merge(details)
	go(State.ERROR, params)


func state_name() -> String:
	return _state_name(state)


func _state_for_path(path: String) -> int:
	for key: int in SCENES:
		if String(SCENES[key]) == path:
			return key
	return State.MENU


func _on_story_started(_story: Story, _mode: String) -> void:
	if state == State.PLAY:
		# Started again while already standing on the play screen - a story that resumed, or a member
		# re-synced onto the group's step. Rebuild it: that is how the screen comes back showing the
		# step it resumed on (OI-32).
		go(State.PLAY)
		return
	_go_to_story()


func _on_story_completed(story: Story) -> void:
	go(State.COMPLETE, {"story_id": story.id})


func _on_connection_state(connected: bool, reason: String) -> void:
	if connected:
		return
	if Session.is_reconnecting():
		# The transport is dialling again and the room is usually still there (ADR-0015). Throwing the
		# player at the problem screen here would end a game that is about to continue (OI-07).
		return
	if state != State.PLAY and state != State.LOBBY:
		return
	if Session.wanting_room():
		# The retry budget is spent, but the room is not necessarily gone with it: a phone that was in a
		# room gets the room back as something to press, not just a reason (ADR-0016, OI-31).
		report_problem(reason, Session.room_loss(Session.ROOM_LOSS_RETRY))
		return
	report_problem(reason)


## A room the relay no longer has, which is what a relay restart does to every one of them (ADR-0017).
## Whoever started that room may start it again and a member may not (ADR-0016), so the two need different
## offers - and App decides which one the problem screen shows rather than a screen guessing from a
## sentence (OI-31).
func _on_room_renewed(info: Dictionary) -> void:
	if String(info.get("kind", "")) != "gone":
		return
	if state != State.PLAY and state != State.LOBBY:
		return
	var code := String(info.get("code", ""))
	var was_host := bool(Session.client.wanted_room().get("was_host", false))
	var kind := Session.ROOM_LOSS_RETRY if was_host else Session.ROOM_LOSS_NEW_CODE
	var message := (
		tr("NET_ROOM_LOST") % RoomCode.for_display(code)
		if was_host
		else tr("NET_ROOM_GONE") % RoomCode.for_display(code)
	)
	var details: Dictionary = Session.room_loss(kind)
	# What the relay actually said is technical - "no room with code ABC-DE2" - so it belongs on the detail
	# line a player can copy for support, not as the line they are spoken to.
	details["details"] = String(info.get("reason", ""))
	report_problem(message, details)


func _on_server_message(text: String) -> void:
	message = text


func _state_name(value: int) -> String:
	match value:
		State.BOOT:
			return "BOOT"
		State.MENU:
			return "MENU"
		State.STORY_BROWSER:
			return "STORY_BROWSER"
		State.CREATE_GAME:
			return "CREATE_GAME"
		State.JOIN_GAME:
			return "JOIN_GAME"
		State.LOBBY:
			return "LOBBY"
		State.PLAY:
			return "PLAY"
		State.SETTINGS:
			return "SETTINGS"
		State.COMPLETE:
			return "COMPLETE"
		_:
			return "ERROR"