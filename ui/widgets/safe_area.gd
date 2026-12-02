class_name SafeArea
extends RefCounted
## Insets for notches, punch-holes and home-bar areas.
##
## Godot reports the safe rectangle of the display in screen coordinates; the window may
## not start at (0,0), so the insets are computed against the display safe area and
## applied as container margins. On desktop the safe area equals the whole screen, so this
## is a no-op there.

static func insets() -> Dictionary:
	var result := {"left": 0, "top": 0, "right": 0, "bottom": 0}

	var safe: Rect2 = DisplayServer.get_display_safe_area()
	var size: Vector2i = DisplayServer.window_get_size()
	if size.x <= 0 or size.y <= 0:
		return result

	result["left"] = maxi(0, safe.position.x)
	result["top"] = maxi(0, safe.position.y)
	result["right"] = maxi(0, size.x - (safe.position.x + safe.size.x))
	result["bottom"] = maxi(0, size.y - (safe.position.y + safe.size.y))
	return result


static func apply(container: Control) -> void:
	if container == null:
		return
	if container is MarginContainer:
		var margins := insets()
		var box := container as MarginContainer
		box.add_theme_constant_override("margin_left", margins["left"])
		box.add_theme_constant_override("margin_top", margins["top"])
		box.add_theme_constant_override("margin_right", margins["right"])
		box.add_theme_constant_override("margin_bottom", margins["bottom"])