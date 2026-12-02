class_name Story
extends RefCounted
## A parsed, validated story (the compiled form of content/stories/<id>/story.json).
##
## Everything a screen needs to render a beat is reachable from here: the step, its
## localized text, its puzzle type and its gates. The story carries no answer logic of
## its own beyond the `verify` block, which keeps story files readable by authors.

var id: String = ""
var title: Variant = null
var schema_version: int = 0
var entry_step_id: String = ""
var chapters: Array[StoryChapter] = []
var steps: Dictionary = {}
var texts: Dictionary = {}
var manifest: Dictionary = {}
var locale: String = "en"
var source_dir: String = ""
var warnings: PackedStringArray = []


func step(step_id: String) -> StoryStep:
	return steps.get(step_id, null)


func has_step(step_id: String) -> bool:
	return steps.has(step_id)


func step_count() -> int:
	var count := 0
	for step_id: String in steps:
		var step: StoryStep = steps[step_id]
		if step != null and not step.is_terminal():
			count += 1
	return count


func chapter_of(step_id: String) -> StoryChapter:
	for chapter: StoryChapter in chapters:
		if chapter.step_ids.has(step_id):
			return chapter
	return null


func chapter_by_id(chapter_id: String) -> StoryChapter:
	for chapter: StoryChapter in chapters:
		if chapter.id == chapter_id:
			return chapter
	return null


## Resolves a text_id for the loaded locale, falling back to the key itself so a
## missing translation shows something readable instead of nothing.
func text(text_id: String) -> String:
	if text_id.is_empty():
		return ""
	if texts.has(text_id):
		return String(texts[text_id])
	return text_id


func localize(value: Variant, fallback: String = "") -> String:
	if value is String:
		return text(String(value))
	if value is Dictionary:
		var table: Dictionary = value
		if table.has(locale):
			return String(table[locale])
		for key: String in table:
			return String(table[key])
	return fallback


func title_text() -> String:
	return localize(title, id)


func required_sensors() -> PackedStringArray:
	var sensors: PackedStringArray = []
	for sensor: Variant in manifest.get("required_sensors", []):
		sensors.append(String(sensor))
	return sensors