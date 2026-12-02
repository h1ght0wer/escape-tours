class_name StoryStep
extends RefCounted
## One playable beat of a story: a text card, a puzzle, a manual confirmation or the ending.
##
## Steps are addressed by a globally unique id inside a story so that a chapter can
## branch into another chapter without awkward paths. `"next"` values are step ids, and
## the loader guarantees the implicit terminal step id `"end"` always exists.

const KIND_NARRATIVE := "narrative"
const KIND_PUZZLE := "puzzle"
const KIND_CONFIRM := "confirm"
const KIND_END := "end"

const KNOWN_KINDS: Array[String] = [KIND_NARRATIVE, KIND_PUZZLE, KIND_CONFIRM, KIND_END]

var id: String = ""
var chapter_id: String = ""
var kind: String = KIND_NARRATIVE
var puzzle_type: String = ""
var text_id: String = ""
var next_id: String = ""
var requires: Dictionary = {}
var fallback: Dictionary = {}
var hints: Array = []
var verify: Dictionary = {}
var success: Dictionary = {}
var fail: Dictionary = {}
var clue: Dictionary = {}
var actions: Array = []
var order_in_chapter: int = 0
var raw: Dictionary = {}


static func from_dict(dict: Dictionary, p_chapter_id: String, p_order: int) -> StoryStep:
	var step := StoryStep.new()
	step.raw = dict
	step.chapter_id = p_chapter_id
	step.order_in_chapter = p_order
	step.id = String(dict.get("id", ""))
	step.kind = String(dict.get("kind", KIND_NARRATIVE))
	step.text_id = String(dict.get("text_id", ""))
	step.next_id = String(dict.get("next", ""))

	var puzzle: Variant = dict.get("puzzle", {})
	if puzzle is Dictionary:
		step.puzzle_type = String((puzzle as Dictionary).get("type", ""))

	for key: String in ["requires", "fallback", "verify", "success", "fail", "clue"]:
		var value: Variant = dict.get(key, {})
		if value is Dictionary:
			step.set_field(key, value)
		elif value != null:
			push_warning("Step '%s' field '%s' must be an object and was ignored" % [step.id, key])

	for key: String in ["hints", "actions"]:
		var value: Variant = dict.get(key, [])
		if value is Array:
			step.set_field(key, value)
		elif value != null:
			push_warning("Step '%s' field '%s' must be an array and was ignored" % [step.id, key])

	return step


func set_field(key: String, value: Variant) -> void:
	match key:
		"requires":
			requires = value
		"fallback":
			fallback = value
		"verify":
			verify = value
		"success":
			success = value
		"fail":
			fail = value
		"clue":
			clue = value
		"hints":
			hints = value
		"actions":
			actions = value


func is_puzzle() -> bool:
	return kind == KIND_PUZZLE


func is_confirm() -> bool:
	return kind == KIND_CONFIRM


func is_terminal() -> bool:
	return kind == KIND_END


## Where a solved step goes: success.next for puzzles, `next` for everything else.
func next_on_success() -> String:
	var from_success := String(success.get("next", ""))
	if not from_success.is_empty():
		return from_success
	return next_id


func next_on_failure() -> String:
	var from_fail := String(fail.get("next", ""))
	if not from_fail.is_empty():
		return from_fail
	return id


func max_tries() -> int:
	return int(puzzle_setting("max_tries", 0))


func puzzle_setting(key: String, fallback_value: Variant) -> Variant:
	# The puzzle object lives in raw so unknown authoring keys stay reachable for tools.
	var puzzle: Variant = raw.get("puzzle", {})
	if puzzle is Dictionary:
		return (puzzle as Dictionary).get(key, fallback_value)
	return fallback_value


func target_id() -> String:
	var requires_target: Variant = requires.get("inside_radius", {})
	if requires_target is Dictionary and not String((requires_target as Dictionary).get("target", "")).is_empty():
		return String((requires_target as Dictionary).get("target", ""))
	var clue_target: Variant = clue.get("target", "")
	return String(clue_target)


func describe() -> String:
	return "step '%s' [%s%s]" % [id, kind, ("/" + puzzle_type) if is_puzzle() else ""]