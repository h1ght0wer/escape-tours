class_name UiStyle
extends RefCounted
## Applies the look of the game to controls built in code.
##
## The scaffold builds its UI in GDScript instead of hand-written .tscn layout so the
## screens stay reviewable in a diff; when real art arrives, keep these helpers (they set
## the sizes and colours) and move the layout into the editor.
##
## Theme overrides are used instead of a .tres Theme because they need no theme-type
## bookkeeping and survive a future theme file swap.

const BG := Color(0.086, 0.11, 0.14)
const PANEL := Color(0.137, 0.169, 0.212)
const PANEL_EDGE := Color(0.22, 0.27, 0.33)
const TEXT := Color(0.93, 0.95, 0.97)
const MUTED := Color(0.62, 0.68, 0.74)
const ACCENT := Color(0.95, 0.72, 0.25)
const GOOD := Color(0.45, 0.85, 0.55)
const BAD := Color(0.95, 0.45, 0.42)


static func label(text: String, font_size: int = UiMetrics.FONT_BODY, color: Color = TEXT) -> Label:
	var node := Label.new()
	node.text = text
	node.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	node.add_theme_font_size_override("font_size", font_size)
	node.add_theme_color_override("font_color", color)
	node.custom_minimum_size = Vector2(0, font_size + 12)
	return node


static func heading(text: String) -> Label:
	var node := label(text, UiMetrics.FONT_H1)
	node.add_theme_color_override("font_color", ACCENT)
	return node


static func body(text: String) -> Label:
	return label(text, UiMetrics.FONT_BODY)


static func muted(text: String) -> Label:
	return label(text, UiMetrics.FONT_SMALL, MUTED)


static func button(text: String, large: bool = false) -> Button:
	var node := Button.new()
	node.text = text
	node.custom_minimum_size = Vector2(0, UiMetrics.BUTTON_HEIGHT_LARGE if large else UiMetrics.BUTTON_HEIGHT)
	node.add_theme_font_size_override("font_size", UiMetrics.FONT_BUTTON)
	node.focus_mode = Control.FOCUS_ALL
	return node


static func quiet_button(text: String) -> Button:
	var node := button(text)
	node.add_theme_color_override("font_color", MUTED)
	return node


static func text_field(placeholder: String = "") -> LineEdit:
	var node := LineEdit.new()
	node.placeholder_text = placeholder
	node.custom_minimum_size = Vector2(0, UiMetrics.FIELD_HEIGHT)
	node.add_theme_font_size_override("font_size", UiMetrics.FONT_BODY)
	return node


static func panel() -> PanelContainer:
	var node := PanelContainer.new()
	node.add_theme_stylebox_override("panel", _panel_style())
	return node


static func card(title: String, subtitle: String = "") -> PanelContainer:
	var container := panel()
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", UiMetrics.GAP_SMALL)
	column.add_child(label(title, UiMetrics.FONT_H2))
	if not subtitle.is_empty():
		column.add_child(muted(subtitle))
	container.add_child(column)
	return container


static func spacer(gap: int = UiMetrics.GAP) -> Control:
	var node := Control.new()
	node.custom_minimum_size = Vector2(0, gap)
	return node


static func _panel_style() -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = PANEL
	style.border_color = PANEL_EDGE
	style.set_border_width_all(2)
	style.set_corner_radius_all(14)
	style.content_margin_left = UiMetrics.MARGIN / 2
	style.content_margin_right = UiMetrics.MARGIN / 2
	style.content_margin_top = UiMetrics.MARGIN / 2
	style.content_margin_bottom = UiMetrics.MARGIN / 2
	return style