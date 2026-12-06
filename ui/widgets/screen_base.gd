class_name ScreenBase
extends Control
## Shared skeleton for every screen: safe-area margins, a scrollable column, heading,
## feedback line, status line and a back button. Subclasses only implement build().
##
## Screens are created by Router, which calls set_params() before add_child() so a screen
## can read its parameters while building itself in _ready().

var params: Dictionary = {}
var margins: MarginContainer
var column: VBoxContainer
var content: VBoxContainer
var heading_label: Label
var subheading_label: Label
var feedback_label: Label
var status_label: Label
var back_button: Button

var feedback_clear_seconds := 6.0
var _feedback_timer := 0.0

## Soft-keyboard handling (finding: the on-screen keyboard covers the field being edited).
## Android draws the keyboard over the window instead of resizing it, so a field near the
## bottom of the screen is hidden while it is edited. The screen keeps the field that just
## took focus and scrolls it above the keyboard once the keyboard reports its height.
var _scroll_container: ScrollContainer
var _keyboard_field: Control
var _keyboard_frames := 0


func set_params(new_params: Dictionary) -> void:
	params = new_params


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_build_skeleton()
	SafeArea.apply(margins)
	get_viewport().gui_focus_changed.connect(_on_gui_focus_changed)
	build()


## Subclasses override this to fill `content`.
func build() -> void:
	pass


## Override to take over the back gesture (Android back, Escape) and return true when the screen
## handled it itself. Returning false leaves the decision to App and Router.
func on_back_request() -> bool:
	return false


func add_control(node: Control) -> void:
	content.add_child(node)


func add_spacer(gap: int = UiMetrics.GAP) -> void:
	content.add_child(UiStyle.spacer(gap))


func set_heading(text: String) -> void:
	heading_label.text = text


func set_subheading(text: String) -> void:
	subheading_label.text = text
	subheading_label.visible = not text.is_empty()


func set_feedback(text: String, ok: bool = true) -> void:
	feedback_label.text = text
	feedback_label.visible = not text.is_empty()
	feedback_label.add_theme_color_override("font_color", UiStyle.GOOD if ok else UiStyle.BAD)
	_feedback_timer = feedback_clear_seconds


func set_status(text: String) -> void:
	status_label.text = text
	status_label.visible = not text.is_empty()


## Tell the player why a story refused to load. A story that is not on the device or that the
## validator rejected is not a passing remark - it is a story they cannot play, so it goes to the
## problem screen with the reason, where it can be read and copied (ADR-0009). Everything else,
## like a relay that is not connected yet, stays as inline feedback on this screen.
func report_load_failure(result: Dictionary) -> void:
	var reason := String(result.get("reason", tr("COMMON_LOAD_FAILED")))
	set_feedback(reason, false)
	if bool(result.get("refused", false)):
		# Deferred: a screen that fails while it is still building itself must not free itself
		# mid-frame, and the reason is already on screen if the switch is refused.
		call_deferred("_open_problem_screen", reason, result)


func _open_problem_screen(reason: String, result: Dictionary) -> void:
	# `kind` and `story_id` travel with the refusal so the problem screen can offer the way out
	# instead of only the reason (ADR-0014, OI-30).
	var details: Dictionary = {
		"story_id": String(result.get("story_id", "")),
		"kind": String(result.get("kind", Session.REFUSAL_NONE)),
		# A save this build cannot read is repaired differently from a story that failed validation, so which
		# of the two it is travels with the refusal (ADR-0011, OI-17).
		"save_problem": bool(result.get("save_problem", false)),
	}
	App.report_problem(reason, details)


func set_back_visible(visible: bool) -> void:
	back_button.visible = visible


func _process(delta: float) -> void:
	if not feedback_label.text.is_empty():
		_feedback_timer -= delta
		if _feedback_timer <= 0.0:
			feedback_label.text = ""
			feedback_label.visible = false
	_track_keyboard(delta)


## A field that just took focus is tracked for a short while: the keyboard height arrives a
## frame or two late, and on Android 7/8 it can read 0 on the first open (DisplayServer docs).
## Once the height is known the field is scrolled above the keyboard; if it never is, the
## tracking is dropped so a field edited with no keyboard (desktop) costs nothing.
func _track_keyboard(_delta: float) -> void:
	if _keyboard_field == null:
		return
	if DisplayServer.virtual_keyboard_get_height() > 0:
		_scroll_above_keyboard(_keyboard_field)
		_keyboard_field = null
		return
	_keyboard_frames -= 1
	if _keyboard_frames <= 0:
		_keyboard_field = null


func _on_gui_focus_changed(control: Control) -> void:
	if control is LineEdit:
		_keyboard_field = control
		_keyboard_frames = 30


## Scrolls this screen's ScrollContainer so the bottom of `field` sits above the soft
## keyboard. Does nothing when no keyboard is up (desktop) or the field already fits.
func _scroll_above_keyboard(field: Control) -> void:
	if _scroll_container == null or not is_instance_valid(field):
		return
	var keyboard_height := DisplayServer.virtual_keyboard_get_height()
	if keyboard_height <= 0:
		return
	var visible_bottom := float(get_viewport().get_visible_rect().size.y) - keyboard_height
	var overflow := field.get_global_rect().end.y - visible_bottom
	if overflow > 0.0:
		_scroll_container.set_deferred(&"scroll_vertical", _scroll_container.scroll_vertical + int(ceil(overflow)))


func _build_skeleton() -> void:
	# Opaque background: Router keeps the whole back stack in one container, so without this
	# the screens below the current one show through and their buttons and fields overlap
	# (finding from Android testing, 2026-12).
	var background := ColorRect.new()
	background.color = UiStyle.BG
	background.set_anchors_preset(Control.PRESET_FULL_RECT)
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(background)

	margins = MarginContainer.new()
	margins.set_anchors_preset(Control.PRESET_FULL_RECT)
	margins.add_theme_constant_override("margin_left", UiMetrics.MARGIN)
	margins.add_theme_constant_override("margin_top", UiMetrics.MARGIN)
	margins.add_theme_constant_override("margin_right", UiMetrics.MARGIN)
	margins.add_theme_constant_override("margin_bottom", UiMetrics.MARGIN)
	add_child(margins)

	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll_container = scroll
	margins.add_child(scroll)

	column = VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_theme_constant_override("separation", UiMetrics.GAP)
	scroll.add_child(column)

	heading_label = UiStyle.heading(tr("APP_TITLE"))
	column.add_child(heading_label)

	subheading_label = UiStyle.muted("")
	subheading_label.visible = false
	column.add_child(subheading_label)

	column.add_child(UiStyle.spacer(UiMetrics.GAP_SMALL))

	content = VBoxContainer.new()
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.add_theme_constant_override("separation", UiMetrics.GAP)
	column.add_child(content)

	feedback_label = UiStyle.body("")
	feedback_label.visible = false
	column.add_child(feedback_label)

	status_label = UiStyle.muted("")
	status_label.visible = false
	column.add_child(status_label)

	back_button = UiStyle.quiet_button(tr("COMMON_BACK"))
	back_button.pressed.connect(_on_back_pressed)
	column.add_child(back_button)


func _on_back_pressed() -> void:
	# Same path as the Android gesture and Escape, so a tap and a swipe mean the same thing and a
	# screen's on_back_request() confirmation (the play screen needs two presses) applies to both.
	if App.handle_back():
		return
	go_back()


## Default back behaviour, reached only when App had nothing to unwind. Screens override for
## their own way out.
func go_back() -> void:
	if Router.can_go_back():
		Router.pop()
	else:
		App.enter_menu()