class_name UiMetrics
extends RefCounted
## Shared sizing numbers so every screen hits the same touch targets.
##
## The project renders at a 1080x1920 design resolution with canvas_items stretch, so
## these are design pixels: on a 1080-wide phone they land as ~40dp text and ~96dp-tall
## buttons, which is comfortably above the 48dp minimum touch target on both platforms.

const DESIGN_WIDTH := 1080
const DESIGN_HEIGHT := 1920

const MARGIN := 48
const GAP_SMALL := 12
const GAP := 24
const GAP_LARGE := 48

const BUTTON_HEIGHT := 112
const BUTTON_HEIGHT_LARGE := 144
const FIELD_HEIGHT := 112

const FONT_H1 := 68
const FONT_H2 := 48
const FONT_BODY := 34
const FONT_SMALL := 26
const FONT_BUTTON := 40
const FONT_CODE := 96

const MAX_TEXT_WIDTH := 900
const MAX_CODE_LENGTH := 8