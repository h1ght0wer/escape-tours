class_name CheckReport
extends RefCounted
## Tiny assertion helper for the headless check scenes (tests/).
##
## There is no unit-test framework in this project yet, and adding one is a decision worth
## making deliberately (see docs/decisions/). Until then these check scenes give the same
## thing CI needs: named assertions and a non-zero exit code on failure.

var failures: PackedStringArray = []
var passed := 0
var suite: String = ""


func _init(p_suite: String = "checks") -> void:
	suite = p_suite


func check(label: String, condition: bool, detail: String = "") -> bool:
	if condition:
		passed += 1
		print("ok    [%s] %s" % [suite, label])
		return true
	var line := label
	if not detail.is_empty():
		line = "%s (%s)" % [label, detail]
	failures.append(line)
	print("FAIL  [%s] %s" % [suite, line])
	return false


func check_eq(label: String, got: Variant, expected: Variant) -> bool:
	return check(label, got == expected, "got %s, expected %s" % [str(got), str(expected)])


func report() -> int:
	if failures.is_empty():
		print("PASS  [%s] %d checks" % [suite, passed])
		return 0
	print("FAILED [%s] %d of %d checks" % [suite, failures.size(), passed + failures.size()])
	for line: String in failures:
		print("  - %s" % line)
	return 1