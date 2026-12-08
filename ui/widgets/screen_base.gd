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
## took focus and scrolls it above the keyboard.
##
## Two earlier attempts came back still broken on the phone, and measuring the Settings screen
## said why (OI-33, docs/design/review_log.md). Both are fixed here:
##
##  - v0.2.1 trusted `DisplayServer.virtual_keyboard_get_height()`, and that phone answers 0 with
##    the keyboard open (Godot issue #66303: the Android path does not honour the engine's own
##    resize setting), so the scroll never ran at all.
##  - v0.2.2 measured the window shrink and otherwise assumed 420 px - and the field was still
##    under the keyboard, for two reasons:
##      * `ScrollContainer` clamps `scroll_vertical` to `content height - container height`. The
##        relay field is the last editable row on Settings with only ~470 design px below it, so
##        on a 1080x2400 phone it could never be lifted above y=1930 however hard the code pushed:
##        scrolling can only ever bring the *end of the content* to the *bottom of the viewport*.
##        Measured there: 552 px of lift available where a 1100 px keyboard needed 630. The spacer
##        built in `_build_skeleton()` and sized by `_set_keyboard_headroom()` is the content that
##        was missing under the field, and it is why this version works at all.
##      * 420 was reasoned as "a quarter of a 1920-tall viewport", but `stretch/aspect=expand`
##        makes this project's viewport 2400 design px tall on a modern phone and its IME 40-45%
##        of that. Judged against 420 the overflow test found nothing to fix and did nothing. The
##        fallback is a fraction of the viewport actually in use now, and only on a platform that
##        can have an on-screen keyboard - desktop no longer scrolls for a keyboard that is not
##        there.
##
## Every height here is compared in design pixels. `window_get_size()` and
## `virtual_keyboard_get_height()` report device pixels, and `canvas_items` stretch scales the
## canvas by `min(window / base viewport)` - 1.0 on a 1080-wide phone, 1.33 on a 1440-wide one,
## both measured against this engine rather than assumed (ADR-0013).
var _scroll_container: ScrollContainer
var _keyboard_field: Control
var _keyboard_spacer: Control
var _keyboard_frames := 0
var _keyboard_window_before := -1.0

## The tallest keyboard-driven window shrink any screen in this process has measured, in design
## pixels. Session-wide on purpose: it is the same IME for every screen, and the screen that
## measured it may be gone by the time another one needs the number. 0 means "never measured".
static var _measured_keyboard_height: int = 0

## The fallback for a platform that can show an on-screen keyboard but says nothing about it: this
## fraction of the viewport height actually in use, never less than `KEYBOARD_FALLBACK_MIN_HEIGHT`.
## A phone IME measures 40-45% of the screen, so this errs towards scrolling the field higher than
## strictly needed - the cheap mistake to make here, since the other direction hides the field.
const KEYBOARD_FALLBACK_FRACTION := 0.42
const KEYBOARD_FALLBACK_MIN_HEIGHT := 420

## Slack kept between the bottom of the field and the top of the keyboard.
const KEYBOARD_SCROLL_MARGIN := UiMetrics.GAP_SMALL

## Extra room added under the last row of the column while a field is focused, on top of the
## keyboard height, so the clamp can never strand a field again.
const KEYBOARD_SPACER_EXTRA := UiMetrics.GAP

## Test seam, and the only way to state a keyboard height this engine will not report: >0 overrides
## every source below with this many design pixels. `tests/ui_checks.gd` uses it to hold the scroll
## against the heights a real phone IME measures, which no headless run can produce by itself.
static var forced_keyboard_height: int = 0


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


## A field that just took focus is tracked for as long as it keeps focus: the keyboard height
## arrives a frame or two late, and on Android 7/8 it can read 0 on the first open (DisplayServer
## docs), so what covers the bottom of the screen is re-decided every frame rather than once.
func _track_keyboard(_delta: float) -> void:
	if _keyboard_field == null or not is_instance_valid(_keyboard_field):
		return
	# The player moved on - or the IME closed and took the focus with it. Stop, and hand the room
	# the spacer borrowed back to the column.
	if get_viewport().gui_get_focus_owner() != _keyboard_field:
		_end_keyboard_tracking()
		return
	# The window is sampled while a field is tracked: that is what turns "the window grew when a
	# field took focus" into a measured keyboard height on the phones that do resize.
	_sample_window_shrink()
	var coverage := _keyboard_coverage()
	if coverage > 0.0:
		# The headroom first, the scroll second. Without room under the field there is nothing for
		# the scroll to move up, and that is the whole of the v0.2.2 failure.
		_set_keyboard_headroom(int(ceil(coverage)) + KEYBOARD_SPACER_EXTRA)
		_scroll_above_keyboard(_keyboard_field, coverage)
	_keyboard_frames -= 1
	if _keyboard_frames <= 0:
		# A platform that reports the keyboard can be believed when it says there is none. One that
		# reports nothing is tracked on the fallback until focus moves elsewhere, because on the
		# phone this fix exists for the IME can open a second or two after the field took focus.
		if coverage <= 0.0 and DisplayServer.virtual_keyboard_get_height() <= 0:
			_end_keyboard_tracking()
		else:
			_keyboard_frames = 30


func _on_gui_focus_changed(control: Control) -> void:
	if control is LineEdit:
		_keyboard_field = control
		_keyboard_frames = 30
		# Snapshot the window at the moment of focus, before the IME has had a chance to resize it:
		# every later comparison is against this height.
		var size: Vector2i = DisplayServer.window_get_size()
		_keyboard_window_before = float(size.y) if size.y > 0 else -1.0


func _end_keyboard_tracking() -> void:
	_keyboard_field = null
	_keyboard_window_before = -1.0
	_set_keyboard_headroom(0)


## Watches the window while a field is tracked. A keyboard that resizes the window shows up as the
## window getting shorter, remembered session-wide in design pixels; a keyboard that does not (the
## Android case this fix exists for) shows up as nothing at all - which is why `_keyboard_coverage`
## has a fallback rather than giving up.
func _sample_window_shrink() -> void:
	var size: Vector2i = DisplayServer.window_get_size()
	if size.y <= 0:
		return
	if _keyboard_window_before < 0.0:
		_keyboard_window_before = float(size.y)
		return
	if float(size.y) >= _keyboard_window_before:
		return
	var before := Vector2i(size.x, int(_keyboard_window_before))
	var shrink := int(round(_device_to_design(_keyboard_window_before - float(size.y), before)))
	if shrink > _measured_keyboard_height:
		_measured_keyboard_height = shrink


## True when this window has visibly shrunk since the field took focus: the platform already moved
## the viewport above the keyboard, so there is nothing left to subtract from it - subtracting the
## height anyway would move the field twice the distance it needs.
func _window_resized_for_keyboard() -> bool:
	var height := float(DisplayServer.window_get_size().y)
	return _keyboard_window_before > 0.0 and height > 0.0 and height < _keyboard_window_before - 1.0


## How far up from the bottom of the viewport the on-screen keyboard reaches, in design pixels.
## 0 means "nothing covers the bottom of this screen", which is the honest answer on a desktop.
func _keyboard_coverage() -> float:
	if forced_keyboard_height > 0:
		return float(maxi(0, forced_keyboard_height))
	if _window_resized_for_keyboard():
		return 0.0
	var reported := _device_to_design(
		float(DisplayServer.virtual_keyboard_get_height()), DisplayServer.window_get_size())
	if reported > 0.0:
		return reported
	if not _platform_shows_onscreen_keyboard():
		return 0.0
	var viewport_height := float(get_viewport().get_visible_rect().size.y)
	return maxf(float(KEYBOARD_FALLBACK_MIN_HEIGHT),
		maxf(float(_measured_keyboard_height), viewport_height * KEYBOARD_FALLBACK_FRACTION))


## The platforms that draw an IME over the window instead of resizing it - the same match idiom as
## platform/sensors/sensor_service.gd. Headless runs are deliberately not in this list: they get a
## keyboard only when one is stated through `forced_keyboard_height`, so no check can pass by
## believing a keyboard exists on a machine that has none.
func _platform_shows_onscreen_keyboard() -> bool:
	match OS.get_name():
		"Android", "iOS":
			return true
	return false


## Device pixels to design pixels for this project's `canvas_items` stretch, which scales by
## `min(window / base viewport)` and expands the longer axis. Measured against this engine rather
## than assumed (ADR-0013): 1080x2400 -> 1080x2400 (1.0), 1440x3120 -> 1080x2340 (1.33),
## 2400x1080 -> 4266x1920 (0.56). Without this the reported and measured heights (device pixels)
## would be compared against control rectangles (design pixels), which is 1.33x apart on a
## 1440-wide phone.
static func _design_scale(window_size: Vector2i) -> float:
	if window_size.x <= 0 or window_size.y <= 0:
		return 1.0
	var base_x := float(ProjectSettings.get_setting("display/window/size/viewport_width"))
	var base_y := float(ProjectSettings.get_setting("display/window/size/viewport_height"))
	if base_x <= 0.0 or base_y <= 0.0:
		return 1.0
	return minf(float(window_size.x) / base_x, float(window_size.y) / base_y)


static func _device_to_design(device_px: float, window_size: Vector2i) -> float:
	var scale := _design_scale(window_size)
	return device_px / scale if scale > 0.0 else device_px


## Room under the last row of the column while a field is focused, in design pixels.
##
## A ScrollContainer can only ever bring the end of its content to the bottom of the viewport, so
## a field with nothing below it can never be scrolled clear of the keyboard no matter what is
## asked for: on a 1080x2400 phone the Settings relay field had 552 px of lift available where a
## 1100 px keyboard needed 630. The spacer is the missing content below it, sized like the keyboard
## so the clamp always has more room than the field needs.
func _set_keyboard_headroom(height: int) -> void:
	if _keyboard_spacer == null or not is_instance_valid(_keyboard_spacer):
		return
	var wanted := maxi(0, height)
	if int(_keyboard_spacer.custom_minimum_size.y) == wanted:
		return
	_keyboard_spacer.custom_minimum_size = Vector2(0, wanted)
	# Containers skip invisible children entirely, so an unused spacer costs not even a gap.
	_keyboard_spacer.visible = wanted > 0


## Scrolls this screen's ScrollContainer so the bottom of `field` sits `KEYBOARD_SCROLL_MARGIN`
## above the keyboard line. Does nothing when nothing covers the bottom of the screen, or when the
## field is already clear of it.
func _scroll_above_keyboard(field: Control, coverage: float) -> void:
	if _scroll_container == null or not is_instance_valid(field) or coverage <= 0.0:
		return
	var keyboard_line := float(get_viewport().get_visible_rect().size.y) - coverage
	var overflow := field.get_global_rect().end.y - keyboard_line + float(KEYBOARD_SCROLL_MARGIN)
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

	# Headroom under the last row for the soft keyboard - see the note at the top of this file.
	# Invisible, and so gap-free, until a field takes focus on a platform that shows a keyboard.
	_keyboard_spacer = Control.new()
	_keyboard_spacer.name = "KeyboardHeadroom"
	_keyboard_spacer.visible = false
	_keyboard_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_child(_keyboard_spacer)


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