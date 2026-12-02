class_name StoryChapter
extends RefCounted
## A named group of steps. Chapters exist for pacing and for the HUD ("Chapter 2 of 3"),
## not for flow: flow is entirely step-to-step via `"next"`.

var id: String = ""
var title: Variant = null
var step_ids: Array[String] = []
var index: int = 0


static func from_dict(dict: Dictionary, p_index: int) -> StoryChapter:
	var chapter := StoryChapter.new()
	chapter.id = String(dict.get("id", ""))
	chapter.title = dict.get("title", null)
	chapter.index = p_index
	var steps: Variant = dict.get("steps", [])
	if steps is Array:
		for entry: Variant in (steps as Array):
			if entry is Dictionary:
				chapter.step_ids.append(String((entry as Dictionary).get("id", "")))
	return chapter


func step_count() -> int:
	return step_ids.size()


func first_step_id() -> String:
	if step_ids.is_empty():
		return ""
	return step_ids[0]