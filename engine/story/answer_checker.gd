class_name AnswerChecker
extends RefCounted
## Client-side answer checking.
##
## This game is casual and cooperative: answers live in story.json next to the clue and
## are checked on the phone. The tradeoff is accepted deliberately - anyone who unpacks
## the .pck can read them. If that ever matters, the fix is confined to this file plus
## story_store/ (fetch a solutions file alongside the story); nothing else moves.
##
## Story JSON declares the method, so authors never touch GDScript:
##   "verify": { "method": "equals",   "expected": 7 }
##   "verify": { "method": "range",    "min": 6, "max": 9 }
##   "verify": { "method": "sequence", "expected": ["left", "right", "left"] }
##   "verify": { "method": "manual" }

const METHODS: Array[String] = ["equals", "count", "range", "sequence", "set_equals", "choice", "manual"]

const WRONG_ANSWER_TEXT_ID := "puzzle.wrong"
const NO_VERIFY_TEXT_ID := "puzzle.no_verify"


static func is_known_method(method: String) -> bool:
	return METHODS.has(method)


## Returns {"ok": bool, "method": String, "message_id": String, "reason": String}
static func check(step: StoryStep, answer: Variant) -> Dictionary:
	if step == null:
		return _result(false, "", NO_VERIFY_TEXT_ID, "no step supplied")

	var method := String(step.verify.get("method", ""))
	if method.is_empty():
		return _result(false, method, NO_VERIFY_TEXT_ID, "step has no verify block")
	if not is_known_method(method):
		return _result(false, method, NO_VERIFY_TEXT_ID, "unsupported verify method '%s'" % method)

	var expected: Variant = step.verify.get("expected", null)
	var case_insensitive: bool = bool(step.verify.get("case_insensitive", true))
	var trimmed: bool = bool(step.verify.get("trim", true))

	match method:
		"manual":
			# The group confirms out loud; the phone only records that it happened.
			return _result(true, method, String(step.success.get("text_id", "")), "manual confirmation")
		"equals", "count":
			return _result(_equals(answer, expected, case_insensitive, trimmed), method, _message_id(step), "")
		"range":
			var value := _to_float(answer)
			if value == INF:
				return _result(false, method, _message_id(step), "answer is not numeric")
			var low := float(step.verify.get("min", -INF))
			var high := float(step.verify.get("max", INF))
			return _result(value >= low and value <= high, method, _message_id(step), "")
		"sequence":
			return _result(_sequences_equal(answer, expected, case_insensitive), method, _message_id(step), "")
		"set_equals":
			return _result(_sets_equal(answer, expected, case_insensitive), method, _message_id(step), "")
		"choice":
			var index := int(_to_float(answer))
			var options: Variant = step.verify.get("options", [])
			if not (options is Array):
				return _result(false, method, _message_id(step), "choice verify needs an options array")
			var list: Array = options as Array
			var hit := index >= 0 and index < list.size() and _equals(answer, list[index], case_insensitive, trimmed)
			return _result(hit, method, _message_id(step), "")
		_:
			return _result(false, method, NO_VERIFY_TEXT_ID, "unsupported verify method '%s'" % method)


static func _message_id(step: StoryStep) -> String:
	return String(step.success.get("text_id", ""))


static func _result(ok: bool, method: String, message_id: String, reason: String) -> Dictionary:
	return {"ok": ok, "method": method, "message_id": message_id, "reason": reason}


static func _equals(answer: Variant, expected: Variant, case_insensitive: bool, trimmed: bool) -> bool:
	# Numbers typed into a string field must still match a numeric expectation.
	if expected is float or expected is int:
		var value := _to_float(answer)
		if value != INF:
			return is_equal_approx(value, float(expected))
	if answer is float or answer is int:
		var expected_number := _to_float(expected)
		if expected_number != INF:
			return is_equal_approx(float(answer), expected_number)

	var got := _stringify(answer, trimmed)
	var want := _stringify(expected, trimmed)
	if case_insensitive:
		return got.to_lower() == want.to_lower()
	return got == want


static func _sequences_equal(answer: Variant, expected: Variant, case_insensitive: bool) -> bool:
	if not (answer is Array) or not (expected is Array):
		return false
	var got: Array = answer as Array
	var want: Array = expected as Array
	if got.size() != want.size():
		return false
	for i in got.size():
		if not _equals(got[i], want[i], case_insensitive, true):
			return false
	return true


static func _sets_equal(answer: Variant, expected: Variant, case_insensitive: bool) -> bool:
	if not (answer is Array) or not (expected is Array):
		return false
	var got: Array = answer as Array
	var pending: Array = (expected as Array).duplicate()
	for entry: Variant in got:
		var found := false
		for i in pending.size():
			if _equals(entry, pending[i], case_insensitive, true):
				pending.remove_at(i)
				found = true
				break
		if not found:
			return false
	return pending.is_empty()


static func _to_float(value: Variant) -> float:
	match typeof(value):
		TYPE_INT, TYPE_FLOAT:
			return float(value)
		TYPE_STRING:
			var text := (value as String).strip_edges()
			if not text.is_valid_float():
				return INF
			return text.to_float()
		_:
			return INF


## Not named _to_string(): GDScript reserves that name for Object.to_string().
static func _stringify(value: Variant, trimmed: bool) -> String:
	var text := ""
	match typeof(value):
		TYPE_STRING:
			text = value
		TYPE_INT:
			text = str(value)
		TYPE_FLOAT:
			text = "%.6f" % value
			text = text.rstrip("0").rstrip(".")
		_:
			text = str(value)
	return text.strip_edges() if trimmed else text