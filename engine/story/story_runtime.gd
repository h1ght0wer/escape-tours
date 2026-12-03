class_name StoryRuntime
extends RefCounted
## Runs a parsed story: step cursor, gates, answers, flags, items, hints and save state.
##
## The runtime is the only place that decides progression, so the same story can be
## played on one phone, in a group over the relay, or headless in CI without any screen
## involved. Everything the UI needs arrives through signals.

## The only fallback mode the runtime can act on, and the only one StoryValidator accepts. A new
## mode changes this constant, StoryValidator and StoryRuntime in one change (guidelines §4).
const FALLBACK_MODE_MANUAL_CONFIRM := "manual_confirm"

var story: Story
var flags: Dictionary = {}
var items: Array[String] = []
var current_step_id: String = ""
var finished := false
var tries_by_step: Dictionary = {}
var entered_at_ms: Dictionary = {}
var hints_used_by_step: Dictionary = {}
var history: Array[String] = []
var last_gate: Dictionary = {}
var fallback_applied: Dictionary = {}
var solved_steps: Array[String] = []

signal step_entered(step: StoryStep, gate: Dictionary)
signal step_solved(step: StoryStep)
signal step_failed(step: StoryStep, message_id: String, result: Dictionary)
signal gate_blocked(step: StoryStep, gate: Dictionary)
signal fallback_applied_for(step: StoryStep, gate: Dictionary)
signal story_finished(story: Story)


func _init(p_story: Story) -> void:
	story = p_story


func start() -> Dictionary:
	finished = false
	history.clear()
	return enter(story.entry_step_id)


func current_step() -> StoryStep:
	if current_step_id.is_empty():
		return null
	return story.step(current_step_id)


## Enters a step and evaluates its `"requires"` gate.
## Returns {"ok", "step", "gate", "fallback_applied", "reason"}.
func enter(step_id: String) -> Dictionary:
	var step := story.step(step_id)
	if step == null:
		Log.error("Story '%s' tried to enter unknown step '%s'" % [story.id, step_id], "StoryRuntime")
		return {"ok": false, "step": null, "gate": {}, "fallback_applied": false, "reason": "unknown step '%s'" % step_id}

	current_step_id = step_id
	entered_at_ms[step_id] = Time.get_ticks_msec()
	history.append(step_id)

	var gate := evaluate_gate(step)
	last_gate = gate

	if bool(gate["ok"]):
		step_entered.emit(step, gate)
		return {"ok": true, "step": step, "gate": gate, "fallback_applied": false, "reason": ""}

	var unavailable: PackedStringArray = gate.get("unavailable", PackedStringArray())
	var fallback: Dictionary = step.fallback

	# The device cannot answer the gate at all: use the authored fallback branch.
	if not fallback.is_empty() and not unavailable.is_empty():
		fallback_applied[step_id] = true
		Log.info("Step '%s' using fallback '%s': %s" % [
			step_id, String(fallback.get("mode", "")), ", ".join(unavailable)
		], "StoryRuntime")
		fallback_applied_for.emit(step, gate)
		step_entered.emit(step, gate)
		return {
			"ok": true, "step": step, "gate": gate, "fallback_applied": true,
			"reason": "gate unavailable on this device",
		}

	gate_blocked.emit(step, gate)
	return {
		"ok": false, "step": step, "gate": gate, "fallback_applied": false,
		"reason": "; ".join(gate.get("unmet", PackedStringArray())),
	}


func evaluate_gate(step: StoryStep) -> Dictionary:
	return StoryConditions.evaluate(step.requires, {"flags": flags, "items": items})


## Re-checks the gate for the current step ("we are standing at the building now").
func retry_gate() -> Dictionary:
	var step := current_step()
	if step == null:
		return {"ok": false, "reason": "no current step"}
	var gate := evaluate_gate(step)
	last_gate = gate
	if bool(gate["ok"]):
		fallback_applied.erase(step.id)
		step_entered.emit(step, gate)
		return {"ok": true, "step": step, "gate": gate, "fallback_applied": false, "reason": ""}
	gate_blocked.emit(step, gate)
	return {
		"ok": false, "step": step, "gate": gate, "fallback_applied": false,
		"reason": "; ".join(gate.get("unmet", PackedStringArray())),
	}


## Group override: the group confirms out loud that they are at the place, so the clue
## can proceed on a device that cannot prove it. Allowed for any step that authored a
## fallback; a step whose gate is measurable still gets a warning logged.
func confirm_fallback() -> Dictionary:
	var step := current_step()
	if step == null:
		return {"ok": false, "reason": "no current step"}
	if step.fallback.is_empty():
		return {"ok": false, "reason": "step '%s' has no fallback" % step.id}
	if bool(last_gate.get("ok", false)):
		return {"ok": true, "reason": "gate already satisfied"}

	var gate := evaluate_gate(step)
	last_gate = gate
	fallback_applied[step.id] = true
	if (gate.get("unavailable", PackedStringArray()) as PackedStringArray).is_empty():
		Log.warn("Step '%s' was confirmed manually although this device could have measured it" % step.id, "StoryRuntime")
	fallback_applied_for.emit(step, gate)
	step_entered.emit(step, gate)
	return {"ok": true, "step": step, "gate": gate, "fallback_applied": true, "reason": "confirmed by group"}


## Group fact: a member confirmed out loud that the group is at the place, so this phone opens the
## authored fallback too. ADR-0015: a fact from the room may open a gate - `_gate_satisfied()` reads
## the local `fallback_applied`, so a phone that never applied the group's confirmation would sit at
## the clue still gated - but it only ever applies to the step this phone is standing on.
func confirm_gate_from_group(step_id: String) -> Dictionary:
	var step := current_step()
	if step == null or step.id != step_id:
		return {"ok": false, "reason": "this phone is not on step '%s'" % step_id}
	if step.fallback.is_empty():
		return {"ok": false, "reason": "step '%s' has no fallback" % step.id}
	if fallback_applied.has(step_id):
		return {"ok": true, "step": step, "gate": last_gate, "fallback_applied": true, "reason": "already confirmed"}

	var gate := evaluate_gate(step)
	last_gate = gate
	fallback_applied[step_id] = true
	fallback_applied_for.emit(step, gate)
	step_entered.emit(step, gate)
	return {"ok": true, "step": step, "gate": gate, "fallback_applied": true, "reason": "confirmed by the group"}


## Group fact: a member completed this step, so the group has completed it. It applies the same
## completion the local phone would have applied - reward, actions, next step - without this device
## answering or measuring anything.
##
## Deliberately a separate method from advance(): advance() is the local path and checks the gate, so
## a relay message cannot walk a phone past a puzzle it has not solved, and a step that two members
## solved in the same second is completed exactly once.
func complete_step_from_group(step_id: String) -> Dictionary:
	var step := current_step()
	if step == null or step.id != step_id:
		return {"ok": false, "reason": "this phone is not on step '%s'" % step_id}
	if finished:
		return {"ok": true, "step": step, "advanced": {}, "reason": "story already finished"}
	if step.is_terminal():
		return {"ok": true, "step": step, "advanced": finish()}
	if solved_steps.has(step.id):
		return {"ok": true, "step": step, "advanced": {}, "reason": "already completed"}

	_complete_step(step)
	return {"ok": true, "step": step, "advanced": _goto(step.next_on_success())}


## Advances a non-puzzle step (narrative card or manual confirmation).
func advance() -> Dictionary:
	var step := current_step()
	if step == null:
		return {"ok": false, "reason": "no current step"}
	if not _gate_satisfied(step):
		return {"ok": false, "reason": "step gate is not satisfied", "gate": last_gate}

	_complete_step(step)
	return _goto(step.next_on_success())


## Submits a candidate answer for the current puzzle step.
func submit_answer(answer: Variant) -> Dictionary:
	var step := current_step()
	if step == null:
		return {"ok": false, "reason": "no current step"}
	if not step.is_puzzle():
		return {"ok": false, "reason": "step '%s' is not a puzzle" % step.id}
	if not _gate_satisfied(step):
		return {
			"ok": false,
			"reason": String(last_gate.get("unmet", PackedStringArray())[0]) if not last_gate.is_empty() else "gate not satisfied",
			"gate": last_gate,
			"step_id": step.id,
		}

	tries_by_step[step.id] = int(tries_by_step.get(step.id, 0)) + 1
	var result := AnswerChecker.check(step, answer)
	result["step_id"] = step.id
	result["tries"] = int(tries_by_step[step.id])

	if bool(result["ok"]):
		var solved_text := String(step.success.get("text_id", ""))
		step_solved.emit(step)
		_complete_step(step)
		result["message_id"] = solved_text
		result["advanced"] = _goto(step.next_on_success())
		return result

	var fail_text := String(step.fail.get("text_id", AnswerChecker.WRONG_ANSWER_TEXT_ID))
	step_failed.emit(step, fail_text, result)
	result["message_id"] = fail_text
	return result


func finish() -> Dictionary:
	finished = true
	story_finished.emit(story)
	return {"ok": true, "finished": true}


func is_finished() -> bool:
	return finished


func has_solved(step_id: String) -> bool:
	return solved_steps.has(step_id)


func tries_for(step_id: String) -> int:
	return int(tries_by_step.get(step_id, 0))


## Hints whose delay has elapsed for the current step.
func available_hints() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var step := current_step()
	if step == null:
		return result
	var elapsed := float(Time.get_ticks_msec() - int(entered_at_ms.get(step.id, Time.get_ticks_msec()))) / 1000.0
	for hint: Variant in step.hints:
		if not (hint is Dictionary):
			continue
		var hint_dict: Dictionary = hint
		if float(hint_dict.get("after_s", 0.0)) <= elapsed:
			result.append(hint_dict)
	return result


func use_hint(index: int = 0) -> Dictionary:
	var hints := available_hints()
	if index < 0 or index >= hints.size():
		return {"ok": false, "reason": "no hint available at index %d" % index}
	var hint: Dictionary = hints[index]
	var step := current_step()
	if step != null:
		hints_used_by_step[step.id] = int(hints_used_by_step.get(step.id, 0)) + 1
	return {"ok": true, "text_id": String(hint.get("text_id", "")), "text": story.text(String(hint.get("text_id", "")))}


func progress() -> Dictionary:
	var step := current_step()
	var chapter: StoryChapter = story.chapter_of(current_step_id)
	var total: int = maxi(story.step_count(), 1)
	return {
		"story_id": story.id,
		"story_title": story.title_text(),
		"chapter_id": chapter.id if chapter != null else "",
		"chapter_index": chapter.index + 1 if chapter != null else 0,
		"chapter_count": story.chapters.size(),
		"step_id": current_step_id,
		"step_kind": step.kind if step != null else "",
		"solved_count": solved_steps.size(),
		"step_count": total,
		"percent": clampf(float(solved_steps.size()) / float(total), 0.0, 1.0),
		"finished": finished,
		"items": items.duplicate(),
		"flags": flags.duplicate(true),
		"tries_total": _total(tries_by_step),
		"hints_total": _total(hints_used_by_step),
	}


func text(text_id: String) -> String:
	return story.text(text_id)


static func _total(counts: Dictionary) -> int:
	var sum := 0
	for key: String in counts:
		sum += int(counts[key])
	return sum


func describe() -> String:
	var step := current_step()
	return "story '%s' -> %s (solved %d/%d%s)" % [
		story.id,
		step.describe() if step != null else "no step",
		solved_steps.size(),
		story.step_count(),
		", finished" if finished else "",
	]


# --- Save/resume state --------------------------------------------------------

func state_dict() -> Dictionary:
	return {
		"story_id": story.id,
		"step_id": current_step_id,
		"flags": flags.duplicate(true),
		"items": items.duplicate(),
		"solved": solved_steps.duplicate(),
		"tries": tries_by_step.duplicate(true),
		"history": history.duplicate(),
		"fallback_applied": fallback_applied.duplicate(true),
		"finished": finished,
	}


## Restores a saved or relayed state into this runtime. `ok` answers one question - does this state fit
## this story - and not "is the gate satisfied here": standing at a clue the group has not opened yet is
## where the player was, and refusing that would turn a resume into a refusal and throw the save away
## (ADR-0011, OI-17). When the step is reachable but its gate is not satisfied, the result says so with
## `gate_ok` false and `gate_reason`, and `enter()` has already emitted `gate_blocked` so the play screen
## shows the gate and its authored fallback. A refusal stays a refusal: a state for another story, or a
## step this story does not have.
func restore_state(state: Dictionary) -> Dictionary:
	if String(state.get("story_id", "")) != story.id:
		return {"ok": false, "reason": "saved state is for story '%s', not '%s'" % [String(state.get("story_id", "")), story.id]}
	flags.clear()
	flags.merge((state.get("flags", {}) as Dictionary))
	items.clear()
	for item: Variant in (state.get("items", []) as Array):
		items.append(String(item))
	solved_steps.clear()
	for solved: Variant in (state.get("solved", []) as Array):
		solved_steps.append(String(solved))
	tries_by_step.clear()
	tries_by_step.merge((state.get("tries", {}) as Dictionary))
	history.clear()
	for entry: Variant in (state.get("history", []) as Array):
		history.append(String(entry))
	fallback_applied.clear()
	fallback_applied.merge((state.get("fallback_applied", {}) as Dictionary))
	finished = bool(state.get("finished", false))
	var step_id := String(state.get("step_id", story.entry_step_id))
	if finished:
		return {"ok": true, "finished": true}
	var entered: Dictionary = enter(step_id)
	if bool(entered.get("ok", false)):
		return entered
	if entered.get("step") == null:
		return entered
	var gate: Dictionary = entered.get("gate", {}) as Dictionary
	return {
		"ok": true,
		"finished": false,
		"step": entered["step"],
		"gate": gate,
		"gate_ok": false,
		"gate_reason": String(entered.get("reason", "")),
		"fallback_applied": fallback_applied.has(step_id),
		"reason": "",
	}


# --- Internals ----------------------------------------------------------------

func _gate_satisfied(step: StoryStep) -> bool:
	return bool(last_gate.get("ok", false)) or fallback_applied.has(step.id)


func _complete_step(step: StoryStep) -> void:
	if not step.is_terminal() and not solved_steps.has(step.id):
		solved_steps.append(step.id)
	_apply_reward(step.success)
	_apply_actions(step.actions)


## success: {"flags": {name: bool}, "items": [item ids], "next": "step id", "text_id": "..."}
func _apply_reward(reward: Dictionary) -> void:
	var reward_flags: Variant = reward.get("flags", {})
	if reward_flags is Dictionary:
		for flag_name: String in (reward_flags as Dictionary):
			flags[flag_name] = bool((reward_flags as Dictionary)[flag_name])

	var reward_items: Variant = reward.get("items", [])
	if reward_items is Array:
		for item: Variant in (reward_items as Array):
			var item_id := String(item)
			if not item_id.is_empty() and not items.has(item_id):
				items.append(item_id)


## actions: [{"kind": "set_flag", "flag": "x", "value": true}, {"kind": "grant_item", "item": "key"}]
func _apply_actions(actions: Array) -> void:
	for action: Variant in actions:
		if not (action is Dictionary):
			continue
		var action_dict: Dictionary = action
		match String(action_dict.get("kind", "")):
			"set_flag":
				flags[String(action_dict.get("flag", ""))] = bool(action_dict.get("value", true))
			"grant_item":
				var item_id := String(action_dict.get("item", ""))
				if not item_id.is_empty() and not items.has(item_id):
					items.append(item_id)
			"remove_item":
				items.erase(String(action_dict.get("item", "")))
			_:
				Log.warn("Unsupported action kind '%s'" % String(action_dict.get("kind", "")), "StoryRuntime")


func _goto(next_id: String) -> Dictionary:
	if next_id.is_empty() or next_id == StoryLoader.TERMINAL_STEP_ID:
		return finish()
	return enter(next_id)