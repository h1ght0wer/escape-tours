class_name Lifecycle
extends Node
## Platform lifecycle for the app shell (child of main.tscn).
##
## A live escape room is mid-puzzle when the phone rings, the group walks out of wifi
## range, or someone presses the Android back gesture. Each of those has to leave the story
## in a resumable state instead of losing it.

func _notification(what: int) -> void:
	match what:
		NOTIFICATION_WM_GO_BACK_REQUEST:
			# application/quit_on_go_back is set to false in project.godot, so this
			# notification is the app's chance to unwind the screen stack instead of
			# letting the back gesture end the session.
			if not App.handle_back():
				_quit("back gesture at the root screen")
		NOTIFICATION_WM_CLOSE_REQUEST:
			_quit("window closed")
		NOTIFICATION_APPLICATION_PAUSED:
			Session.save_progress()
			# A phone that is swiped away is the closest thing to a crash this app gets on purpose, so the
			# run log is written here rather than left to the periodic flush (OI-20).
			Log.flush_to_run_log()
			Log.info("App paused; progress saved", "Lifecycle")
		NOTIFICATION_APPLICATION_RESUMED:
			Log.info("App resumed", "Lifecycle")
		NOTIFICATION_APPLICATION_FOCUS_OUT:
			Session.save_progress()
			Log.flush_to_run_log()
		NOTIFICATION_PREDELETE:
			Session.save_progress()


func _quit(reason: String) -> void:
	Session.save_progress()
	Router.finish_fading()
	Log.flush_to_run_log()
	Log.save_to_file()
	Log.info("Quitting (%s)" % reason, "Lifecycle")
	get_tree().quit()