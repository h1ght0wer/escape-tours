class_name PuzzleRegistry
extends RefCounted
## The single mapping point between a story JSON `puzzle.type` string and its implementation.
##
## Adding a puzzle type = add engine/puzzles/<type>/ with a .gd + .tscn, then add one
## entry here. docs/puzzle_types.md documents the answer contract each type must produce,
## and story_validator rejects story JSON that names a type not listed here — so an
## authoring mistake is caught by tools/story_lint.gd, not by a player.

const ENTRIES: Dictionary = {
	"count_entry": {
		"label": "Count something real and type the number",
		"scene": "res://engine/puzzles/count_entry/count_entry.tscn",
		"answer": "integer",
		"input": "number_pad",
	},
	"text_entry": {
		"label": "Type a word or phrase",
		"scene": "res://engine/puzzles/text_entry/text_entry.tscn",
		"answer": "string",
		"input": "keyboard",
	},
}

const PLANNED: Array[String] = [
	"choice", "combination_lock", "sequence", "photo_task", "compass_bearing",
	"tilt_find", "walk_steps", "timed_search", "group_vote",
]


static func kinds() -> PackedStringArray:
	var result: PackedStringArray = []
	for kind: String in ENTRIES:
		result.append(kind)
	result.sort()
	return result


static func is_known(kind: String) -> bool:
	return ENTRIES.has(kind)


static func get_entry(kind: String) -> Dictionary:
	return ENTRIES.get(kind, {})


static func scene_path(kind: String) -> String:
	return String(ENTRIES.get(kind, {}).get("scene", ""))


static func answer_kind(kind: String) -> String:
	return String(ENTRIES.get(kind, {}).get("answer", "string"))


static func input_mode(kind: String) -> String:
	return String(ENTRIES.get(kind, {}).get("input", "keyboard"))


static func label(kind: String) -> String:
	return String(ENTRIES.get(kind, {}).get("label", kind))