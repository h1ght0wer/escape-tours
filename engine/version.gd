class_name AppVersion
extends RefCounted
## Comparing app versions like "0.1.0" - the thing a story's `min_app_version` is compared against.
##
## Only the engine side has this helper. net/server may not import engine/ (guidelines §1), so the
## relay compares the integer `group_protocol` a client announces instead of a version string
## (ADR-0015). Two small helpers either side of the layer line is cheaper than letting the relay depend
## on the story engine, and each side gets its own test so they cannot drift quietly.
##
## A version is up to three dot-separated numbers. Anything else counts as 0.0.0 and is reported by
## is_valid(), because a story that publishes "1.0-alpha" cannot be checked against anything.

const SEGMENT_COUNT := 3

## The same rule as is_valid(), published as text so content/schema/catalog.schema.json can copy it
## and tools/schema_lint.gd can fail if the two drift.
const PATTERN := "^[0-9]+\\.[0-9]+\\.[0-9]+$"


static func is_valid(text: String) -> bool:
	var segments := text.split(".", false)
	if segments.size() != SEGMENT_COUNT:
		return false
	for segment: String in segments:
		if segment.is_empty() or not segment.is_valid_int():
			return false
	return true


## "0.10.2" -> [0, 10, 2]. Invalid input becomes [0, 0, 0], which makes a bad version refuse rather
## than crash.
static func parse(text: String) -> PackedInt32Array:
	var out := PackedInt32Array([0, 0, 0])
	var segments := text.split(".", false)
	for index in mini(segments.size(), SEGMENT_COUNT):
		if segments[index].is_valid_int():
			out[index] = int(segments[index])
	return out


## -1 when left is older than right, 0 when equal, 1 when newer.
static func compare(left: String, right: String) -> int:
	var a := parse(left)
	var b := parse(right)
	for index in SEGMENT_COUNT:
		if a[index] != b[index]:
			return -1 if a[index] < b[index] else 1
	return 0


static func at_least(have: String, need: String) -> bool:
	return compare(have, need) >= 0


## This build's version, from `application/config/version` in project.godot. Read here rather than
## through an autoload so the story engine, the catalog and the tools all compare against one source
## without anything in engine/ depending on main/ (guidelines §1).
static func current() -> String:
	return String(ProjectSettings.get_setting("application/config/version", "0.0.0"))