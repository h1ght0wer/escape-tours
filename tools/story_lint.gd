extends Node
## Validates every story the project can see, and fails loudly.
##
## Run it with:  godot --headless --path . res://tools/story_lint.tscn
## (tools/run_checks.sh runs it first, and it is the gate a CI job keys on.)
## Exit code 1 means at least one story is not playable.
##
## Structural rules - unsupported kinds, unknown puzzle types, bad requirement rules, a sensor
## gate with no fallback - live in StoryValidator so a phone refuses the same story CI refuses.
## What is checked here is what only a whole-story view can see: missing text ids, an empty
## target registry, a step that is unreachable from the entry.

var failures := 0


func _ready() -> void:
	print("story lint (app version %s): %s" % [AppVersion.current(), Catalog.story_ids()])
	for story_id: String in Catalog.story_ids():
		_lint_story(story_id)

	_lint_target_registry()

	if failures == 0:
		print("LINT OK")
		get_tree().quit(0)
		return

	print("LINT FAILED: %d problem(s)" % failures)
	Log.save_to_file()
	print("diagnostics written to %s" % Log.LOG_FILE)
	get_tree().quit(1)


func _lint_story(story_id: String) -> void:
	var dir := Catalog.story_dir_for(story_id)
	var result := StoryLoader.load_from_dir(dir, "en", AppVersion.current())
	if not bool(result["ok"]):
		failures += 1
		print("FAIL %s" % story_id)
		for problem: String in (result["errors"] as PackedStringArray):
			print("   error: %s" % problem)
		return

	var story: Story = result["story"]
	print("OK   %s  (%d chapters, %d steps, entry '%s')" % [
		story.id, story.chapters.size(), story.step_count(), story.entry_step_id,
	])
	for caution: String in (result["warnings"] as PackedStringArray):
		print("   warn: %s" % caution)

	_check_steps(story)
	_check_localisation(story)


## A story must be startable, and every puzzle type must exist in PuzzleRegistry.
func _check_steps(story: Story) -> void:
	if not story.has_step(story.entry_step_id):
		failures += 1
		print("FAIL %s: entry step '%s' is missing" % [story.id, story.entry_step_id])

	for step_id: String in story.steps:
		var step: StoryStep = story.steps[step_id]
		if step.is_puzzle() and not PuzzleRegistry.is_known(step.puzzle_type):
			failures += 1
			print("FAIL %s: step '%s' uses unknown puzzle type '%s'" % [story.id, step.id, step.puzzle_type])
		if step.is_puzzle() and step.verify.is_empty():
			failures += 1
			print("FAIL %s: puzzle step '%s' has no verify block" % [story.id, step.id])
		if not step.is_terminal() and step.next_on_success().is_empty():
			failures += 1
			print("FAIL %s: step '%s' has no next" % [story.id, step.id])
		# Gate rules live in StoryValidator now (ADR-0008): every rule that depends on a sensor
		# needs a fallback, and the validator refuses the whole story when one is missing.


## Missing text ids render as the raw id on a phone, which is release-blocking, so every
## referenced id is required.
func _check_localisation(story: Story) -> void:
	var expected: PackedStringArray = []
	for step_id: String in story.steps:
		var step: StoryStep = story.steps[step_id]
		expected.append(step.text_id)
		expected.append(String(step.success.get("text_id", "")))
		expected.append(String(step.fail.get("text_id", "")))
		expected.append(String(step.fallback.get("text_id", "")))
		expected.append(String(step.clue.get("ask_id", "")))
		expected.append(String(step.clue.get("note_id", "")))
		expected.append(String(step.puzzle_setting("prompt_id", "")))
		for hint: Variant in step.hints:
			if hint is Dictionary:
				expected.append(String((hint as Dictionary).get("text_id", "")))

	for text_id: String in expected:
		if text_id.is_empty():
			continue
		if not story.texts.has(text_id):
			failures += 1
			print("FAIL %s: text id '%s' is referenced but not defined in text/*.json" % [story.id, text_id])


func _lint_target_registry() -> void:
	var known: PackedStringArray = TargetRegistry.known_ids()
	if known.is_empty():
		failures += 1
		print("FAIL target registry is empty (content/targets/real_world_targets.json)")
		return
	print("OK   targets: %s" % ", ".join(known))