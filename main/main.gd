extends Control
## The single persistent scene of the app (res://main/main.tscn).
##
## Everything below `Screens` is added by Router at runtime, so the app never reloads a
## scene to change screens. That matters on Android, where a scene reload plus a paused
## activity is how a group loses its place in a story.

var screens: Control
var lifecycle: Node


func _ready() -> void:
	# Safe area first: every screen reads the margins this container publishes.
	screens = get_node("Screens") as Control
	SafeArea.apply(screens)

	lifecycle = Lifecycle.new()
	lifecycle.name = "Lifecycle"
	add_child(lifecycle)

	Router.bind_container(screens)
	if not Router.is_bound():
		push_error("Could not bind the screen container: %s" % Router.load_error)
		return

	App.bootstrap(screens)
	_apply_dev_flags()


func _apply_dev_flags() -> void:
	if DevConfig.has_flag("unasked-permissions"):
		# A developer's stand-in for a phone that has never been asked: every permission this app declares
		# goes back to "not asked yet", so the screen that explains one can be looked at on a laptop before
		# anyone ships it to a device (OI-03).
		for permission: String in PermissionFlow.PERMISSIONS:
			var capability := String(PermissionFlow.PERMISSIONS[permission].get("capability", ""))
			if not Sensors.dev_set_permission(capability, SensorProvider.Permission.UNDETERMINED):
				Log.warn("'%s' is not answered by the simulated provider, so its permission state is not simulated"
					% capability, "Main")
		Log.info("Dev flag --unasked-permissions: every permission this app declares is back to 'not asked yet'", "Main")

	var auto_play := DevConfig.auto_play_story_id()
	if auto_play.is_empty():
		return

	var result := Session.start_solo(auto_play)
	if not bool(result["ok"]):
		Log.error("Auto-play of '%s' failed: %s" % [auto_play, String(result["reason"])], "Main")
		App.report_problem(String(result["reason"]))
		return
	App.open_play()

	if DevConfig.has_flag("auto-quit"):
		# Headless CI smoke test: give the story a moment to render its first step.
		await get_tree().create_timer(1.0).timeout
		Session.save_progress()
		Log.save_to_file()
		get_tree().quit(0)