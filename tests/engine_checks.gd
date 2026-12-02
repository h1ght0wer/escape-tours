extends Node
## Engine-level checks: story loading, gates, answer checking, save/resume.
##
## Run with: tools/run_checks.sh
## (or godot --headless --path . res://tests/engine_checks.tscn)
## No screens and no network involved; the play screen is exercised separately with
## `-- --auto-play harbour_windows`.

var checks := CheckReport.new("engine")
var story: Story = null


func _ready() -> void:
	_check_geo_math()
	_check_targets()
	_check_answers()
	_check_story_load()
	_check_playthrough()
	_check_gate_blocked_and_fallback()
	_check_save_resume()
	_check_codes()
	_check_validator_rules()
	_check_story_store_rules()
	_check_app_versions()
	_check_group_facts()

	if checks.report() == 0:
		get_tree().quit(0)
		return
	Log.save_to_file()
	get_tree().quit(1)


func _check_geo_math() -> void:
	var near := GeoMath.distance_m(55.6867, 12.5701, 55.6870, 12.5710)
	checks.check("distance between nearby coordinates is small", near < 100.0, "got %f m" % near)

	var aarhus := GeoMath.distance_m(55.6867, 12.5701, 56.1622, 10.2000)
	checks.check("distance from Copenhagen to Aarhus is over 150 km", aarhus > 150000.0 and aarhus < 220000.0, "got %f m" % aarhus)

	checks.check_eq("turn_from(0, 90) is a right turn", GeoMath.turn_from(0.0, 90.0), 90.0)
	checks.check_eq("turn_from(350, 10) wraps past north", GeoMath.turn_from(350.0, 10.0), 20.0)
	checks.check_eq("turn_from(10, 350) wraps the other way", GeoMath.turn_from(10.0, 350.0), -20.0)
	checks.check_eq("wrap_deg normalises 720", GeoMath.wrap_deg(720.0), 0.0)
	checks.check("distances are formatted for humans", GeoMath.format_distance(1234.0).contains("km"), GeoMath.format_distance(1234.0))


func _check_targets() -> void:
	var known: PackedStringArray = TargetRegistry.known_ids()
	checks.check("target registry loaded", known.size() > 0, str(known))
	checks.check("bundled story target is registered", TargetRegistry.has_target("custom_house"))
	checks.check("target has a usable radius", TargetRegistry.radius_m("custom_house") > 10.0)
	checks.check("unknown target stays unknown", not TargetRegistry.has_target("definitely_not_a_target"))


func _check_answers() -> void:
	var count_step := _make_step({"method": "count", "expected": 9})
	checks.check("count matches a number", bool(AnswerChecker.check(count_step, 9)["ok"]))
	checks.check("count matches a typed number", bool(AnswerChecker.check(count_step, "9")["ok"]))
	checks.check("count rejects the wrong number", not bool(AnswerChecker.check(count_step, 8)["ok"]))
	checks.check("count rejects a word", not bool(AnswerChecker.check(count_step, "nine")["ok"]))

	var word_step := _make_step({"method": "equals", "expected": "lygten", "case_insensitive": true})
	checks.check("equals ignores case and spacing", bool(AnswerChecker.check(word_step, "  LYGTEN ")["ok"]))
	checks.check("equals rejects a different word", not bool(AnswerChecker.check(word_step, "lygen")["ok"]))

	var range_step := _make_step({"method": "range", "min": 6, "max": 9})
	checks.check("range accepts a value inside", bool(AnswerChecker.check(range_step, 7.5)["ok"]))
	checks.check("range rejects a value outside", not bool(AnswerChecker.check(range_step, 12)["ok"]))

	var sequence_step := _make_step({"method": "sequence", "expected": ["left", "right", "left"]})
	checks.check("sequence accepts the right order", bool(AnswerChecker.check(sequence_step, ["Left", "right", "left"])["ok"]))
	checks.check("sequence rejects the wrong order", not bool(AnswerChecker.check(sequence_step, ["left", "left", "right"])["ok"]))

	var manual_step := _make_step({"method": "manual"})
	checks.check("manual is accepted when the group confirms out loud", bool(AnswerChecker.check(manual_step, "")["ok"]))

	var broken: Dictionary = AnswerChecker.check(_make_step({"method": "nonsense"}), "x")
	checks.check("unknown verify method is reported, not swallowed", not bool(broken["ok"]))
	checks.check_eq("unknown verify method names the method", String(broken["reason"]), "unsupported verify method 'nonsense'")


func _make_step(verify: Dictionary) -> StoryStep:
	var step := StoryStep.new()
	step.id = "test_step"
	step.kind = StoryStep.KIND_PUZZLE
	step.puzzle_type = "text_entry"
	step.verify = verify
	step.success = {"text_id": "ok"}
	return step


func _check_story_load() -> void:
	var result := StoryLoader.load_from_dir("res://content/stories/harbour_windows", "en")
	checks.check("bundled story loads and validates", bool(result["ok"]), "; ".join(result["errors"] as PackedStringArray))
	if not bool(result["ok"]):
		return
	story = result["story"]
	checks.check_eq("story id matches its folder", story.id, "harbour_windows")
	checks.check("story has chapters and steps", story.chapters.size() == 2 and story.step_count() >= 5)
	checks.check("terminal step always exists", story.has_step("end"))
	checks.check("story text resolves", story.text("ch1.brief").length() > 10)

	var danish := StoryLoader.load_from_dir("res://content/stories/harbour_windows", "da")
	checks.check("story loads in Danish too", bool(danish["ok"]))
	if bool(danish["ok"]):
		var danish_story: Story = danish["story"]
		checks.check("Danish text differs from English", danish_story.text("ch1.brief") != story.text("ch1.brief"))

	var missing := StoryLoader.load_from_dir("res://content/stories/not_a_story", "en")
	checks.check("a missing story folder is reported", not bool(missing["ok"]))


func _check_playthrough() -> void:
	if story == null:
		checks.check("playthrough skipped because the story did not load", false)
		return

	# Stand the simulated phone at the first clue so the location gate can be satisfied.
	checks.check("simulated position can be moved to a target", Sensors.dev_teleport_to("custom_house"))

	var runtime := StoryRuntime.new(story)
	var entered: Dictionary = runtime.start()
	checks.check("story starts at its entry step", bool(entered["ok"]) and runtime.current_step_id == "brief")

	checks.check("narrative step advances", bool(runtime.advance()["ok"]))
	checks.check("location gate opens when the phone is at the target", bool(runtime.advance()["ok"]), str(runtime.last_gate))

	checks.check_eq("puzzle step reached", runtime.current_step_id, "windows")
	var wrong: Dictionary = runtime.submit_answer(3)
	checks.check("wrong count is rejected", not bool(wrong["ok"]))
	checks.check_eq("wrong answers are counted", runtime.tries_for("windows"), 1)

	var right: Dictionary = runtime.submit_answer(9)
	checks.check("right count is accepted", bool(right["ok"]))
	checks.check("solved step is recorded", runtime.has_solved("windows"))
	checks.check("success grants the story item", runtime.items.has("brass_key"))
	checks.check("success sets the story flag", bool(runtime.flags.get("windows_counted", false)))
	checks.check_eq("success moves to the next step", runtime.current_step_id, "code_word")

	checks.check("flag/item gate opens without a location", bool(runtime.last_gate["ok"]), str(runtime.last_gate))
	checks.check("typed word is accepted regardless of case", bool(runtime.submit_answer(" Lygten ")["ok"]))
	checks.check_eq("last narrative step reached", runtime.current_step_id, "closing")

	var finished: Dictionary = runtime.advance()
	checks.check("story reaches its terminal step", bool(finished["ok"]) and runtime.finished)
	var progress: Dictionary = runtime.progress()
	checks.check("progress counts the solved steps", int(progress["solved_count"]) >= 5, str(progress))
	checks.check_eq("progress is 100 percent when finished", float(progress["percent"]), 1.0)


## The gate must stay closed when the group is simply not there yet, and the authored
## fallback must be reachable when the group confirms out loud.
func _check_gate_blocked_and_fallback() -> void:
	if story == null:
		return
	Sensors.dev_set_position(55.60, 12.10)

	var runtime := StoryRuntime.new(story)
	runtime.start()
	var blocked := runtime.advance()
	checks.check("location gate blocks a phone that is not there", not bool(blocked["ok"]), str(blocked))
	checks.check_eq("blocked group is still shown the blocked step", runtime.current_step_id, "walk_over")

	var gate: Dictionary = blocked.get("gate", {})
	checks.check("blocked gate explains the distance",
		not (gate.get("unmet", PackedStringArray()) as PackedStringArray).is_empty(), str(gate))
	checks.check("retry keeps it closed while the group is away", not bool(runtime.retry_gate()["ok"]))

	var confirmed := runtime.confirm_fallback()
	checks.check("group can confirm presence when a fallback is authored", bool(confirmed["ok"]))
	checks.check("confirmation records the fallback", runtime.fallback_applied.has("walk_over"))

	runtime.advance()
	checks.check_eq("fallback moved the group to the puzzle", runtime.current_step_id, "windows")
	var puzzle_gate := runtime.evaluate_gate(runtime.current_step())
	checks.check("the puzzle gate is still closed on location", not bool(puzzle_gate["ok"]))
	checks.check("puzzle also has an authored fallback", bool(runtime.confirm_fallback()["ok"]))
	checks.check("a puzzle can be answered after a manual confirmation", bool(runtime.submit_answer(9)["ok"]))
	checks.check_eq("manual confirmation did not skip the puzzle reward", runtime.current_step_id, "code_word")


func _check_save_resume() -> void:
	if story == null:
		return
	Sensors.dev_teleport_to("custom_house")
	var runtime := StoryRuntime.new(story)
	runtime.start()
	runtime.advance()
	runtime.advance()
	runtime.submit_answer(9)

	checks.check("progress is saved", SaveStore.save_progress(story.id, runtime.state_dict(), runtime.progress()))
	checks.check("a save exists for the story", SaveStore.has_save(story.id))

	var saved := SaveStore.load_progress(story.id)
	checks.check("save reloads", not saved.is_empty())

	var reloaded := StoryRuntime.new(story)
	reloaded.start()
	var restored: Dictionary = reloaded.restore_state(saved.get("state", {}) as Dictionary)
	checks.check("state restores into a new runtime", bool(restored["ok"]), str(restored))
	checks.check_eq("restored runtime is on the saved step", reloaded.current_step_id, runtime.current_step_id)
	checks.check("restored runtime keeps items", reloaded.items.has("brass_key"))

	var mismatch := reloaded.restore_state({"story_id": "other_story"})
	checks.check("a save from another story is refused", not bool(mismatch["ok"]))

	SaveStore.clear_save(story.id)
	checks.check("clearing a save works", not SaveStore.has_save(story.id))


func _check_codes() -> void:
	var generated := RoomCode.generate()
	checks.check_eq("generated code has the right length", generated.length(), RoomCode.LENGTH)
	checks.check("generated code is valid", RoomCode.is_valid(generated))
	checks.check_eq("codes normalise case and dashes", RoomCode.normalize("abc-def"), "ABCDEF")
	checks.check("ambiguous characters are rejected", RoomCode.normalize("ABC123").is_empty())
	checks.check_eq("display groups the code", RoomCode.for_display("ABCDEF"), "ABC-DEF")


## The rule that keeps a story playable on a device that cannot measure something (ADR-0008): a
## gate built on a sensor needs an authored fallback, and the validator refuses the story without
## one - the same refusal CI and a phone give, because it is the same code.
func _check_validator_rules() -> void:
	checks.check("location is a sensor rule", StoryConditions.is_sensor_rule("inside_radius"))
	checks.check("step counting is a sensor rule", StoryConditions.is_sensor_rule("steps_at_least"))
	checks.check("a required capability is a sensor rule", StoryConditions.is_sensor_rule("capability"))
	checks.check("flags are not a sensor rule", not StoryConditions.is_sensor_rule("flags"))
	checks.check_eq("location needs the gps capability", StoryConditions.sensor_capability("inside_radius"), "gps")
	checks.check_eq("step counting needs the steps capability", StoryConditions.sensor_capability("steps_at_least"), "steps")

	for rule: String in ["inside_radius", "steps_at_least", "capability"]:
		var requires: Dictionary = {"inside_radius": {"target": "custom_house", "radius_m": 40}}
		match rule:
			"steps_at_least":
				requires = {"steps_at_least": 800}
			"capability":
				requires = {"capability": "camera"}
		var blocked := _errors_for_step({"id": "gate", "kind": "confirm", "text_id": "x", "requires": requires, "next": "end"})
		var joined := "; ".join(blocked)
		checks.check("'%s' without a fallback is refused" % rule, not blocked.is_empty(), joined)
		checks.check("...and the reason names the rule", joined.contains(rule), joined)
		checks.check("...and the reason names the fallback", joined.contains("fallback"), joined)

		var rescued := _errors_for_step({
			"id": "gate",
			"kind": "confirm",
			"text_id": "x",
			"requires": requires,
			"fallback": {"mode": StoryRuntime.FALLBACK_MODE_MANUAL_CONFIRM, "text_id": "y"},
			"next": "end",
		})
		checks.check("'%s' with a manual_confirm fallback loads" % rule, rescued.is_empty(), "; ".join(rescued))

	var authored := _errors_for_step({
		"id": "gate",
		"kind": "confirm",
		"text_id": "x",
		"requires": {"flags": {"seen": true}, "items": ["brass_key"], "time_of_day": {"from": "09:00", "to": "17:00"}},
		"next": "end",
	})
	checks.check("a gate on flags, items or time needs no fallback", authored.is_empty(), "; ".join(authored))

	var bad_mode := _errors_for_step({
		"id": "gate",
		"kind": "confirm",
		"text_id": "x",
		"requires": {"inside_radius": {"target": "custom_house", "radius_m": 40}},
		"fallback": {"mode": "assume_yes", "text_id": "y"},
		"next": "end",
	})
	checks.check(
		"only manual_confirm is a supported fallback mode",
		"; ".join(bad_mode).contains("manual_confirm"),
		"; ".join(bad_mode)
	)

	var invented := _errors_for_step({
		"id": "gate",
		"kind": "confirm",
		"text_id": "x",
		"requires": {"sensor": "gps"},
		"fallback": {"mode": "manual_confirm", "text_id": "y"},
		"next": "end",
	})
	checks.check("an invented requirement is refused", "; ".join(invented).contains("unsupported requirement"), "; ".join(invented))


## Validates one step in the smallest story that will pass the rest of the validator.
func _errors_for_step(step: Dictionary) -> PackedStringArray:
	var data := {
		"schema_version": 1,
		"id": "gate_rule",
		"entry": "gate",
		"chapters": [{"id": "only", "steps": [step]}],
	}
	return StoryValidator.validate(data, StoryLoader.SUPPORTED_SCHEMA_VERSIONS, "")


## The story-store rules that decide whether content from somewhere else may be installed at all
## (ADR-0014). This is the offline half; the half with real HTTP is tests/download_checks.gd.
func _check_story_store_rules() -> void:
	var fixture := "res://tests/fixtures/valid/minimal"
	var digest := Checksum.file_sha256(fixture.path_join(StoryLoader.STORY_FILE_NAME))
	var wrong := digest.substr(0, digest.length() - 1) + ("1" if digest.substr(digest.length() - 1) != "1" else "2")

	checks.check("a story file hashes to a digest", not digest.is_empty(), digest)
	checks.check("a sha256 digest is accepted", Checksum.is_valid_digest(digest), digest)
	checks.check("an uppercase digest is accepted", Checksum.is_valid_digest(digest.to_upper()))
	checks.check("a short digest is refused", not Checksum.is_valid_digest("deadbeef"))
	checks.check("a non-hex digest is refused", not Checksum.is_valid_digest("z" + digest.substr(1)))

	var no_digest := Checksum.verify_download(fixture.path_join(StoryLoader.STORY_FILE_NAME), "")
	checks.check("a download with no published checksum is refused", not bool(no_digest["ok"]), str(no_digest))
	var malformed := Checksum.verify_download(fixture.path_join(StoryLoader.STORY_FILE_NAME), "not-a-digest")
	checks.check("a malformed published checksum is refused", not bool(malformed["ok"]), str(malformed))
	var mismatched := Checksum.verify_download(fixture.path_join(StoryLoader.STORY_FILE_NAME), wrong)
	checks.check("a wrong published checksum is refused", not bool(mismatched["ok"]), str(mismatched))
	var verified := Checksum.verify_download(fixture.path_join(StoryLoader.STORY_FILE_NAME), digest)
	checks.check("the published checksum verifies", bool(verified["ok"]), str(verified))

	for usable: String in ["harbour_windows", "a", "a-b_1", "fixture_story"]:
		checks.check("'%s' is a usable story id" % usable, LocalStoryStore.is_valid_story_id(usable))
	for unusable: String in ["../evil", "a/b", "..", ".hidden", "UPPER", "has space", "story_id_that_is_far_too_long_to_be_a_folder_name", ""]:
		checks.check("'%s' is not a usable story id" % unusable, not LocalStoryStore.is_valid_story_id(unusable))

	# An id can arrive from a relay message or a hosted catalog, so nothing may build a path from
	# one until it has been checked.
	checks.check_eq("an unusable id builds no story path", LocalStoryStore.installed_dir("../evil"), "")
	checks.check_eq("an unusable id builds no pack path", LocalStoryStore.pack_path("../evil"), "")
	checks.check_eq("an unusable id builds no scratch path", Catalog.scratch_dir_for("../evil"), "")

	checks.check("a nested JSON path is safe", StoryPack.is_safe_relative_path("text/en.json"))
	for unsafe: String in ["../escape.json", "/etc/passwd", "a//b.json", "..", ""]:
		checks.check("'%s' is not a safe relative path" % unsafe, not StoryPack.is_safe_relative_path(unsafe))

	# Downloaded content has to publish a checksum; the same folder copied in by hand may not.
	var unverified := StoryPack.install_from_folder(fixture, "minimal", "", true)
	checks.check(
		"a required checksum that was never published refuses the install",
		not bool(unverified["ok"]),
		str(unverified)
	)
	checks.check("the refused install left no story folder behind", not LocalStoryStore.is_installed("minimal"))

	var installed := StoryPack.install_from_folder(fixture, "minimal", digest, true)
	checks.check("the verified folder installs", bool(installed["ok"]), str(installed))
	checks.check("the installed story is registered", LocalStoryStore.is_installed("minimal"))
	checks.check_eq(
		"the index records the digest",
		String(LocalStoryStore.record("minimal").get("checksum_sha256", "")),
		digest
	)
	var loaded := StoryLoader.load_from_dir(LocalStoryStore.installed_dir("minimal"))
	checks.check("the installed story loads and validates", bool(loaded["ok"]), str(loaded["errors"]))

	var replaced := StoryPack.install_from_folder(fixture, "minimal", wrong, true)
	checks.check("a mismatched digest on a re-install is refused", not bool(replaced["ok"]), str(replaced))
	checks.check("the refused re-install cleared the old install", not LocalStoryStore.is_installed("minimal"))
	LocalStoryStore.remove("minimal")

	# The store installs bytes; the validator decides whether they are a story a group can finish.
	var broken := "res://tests/fixtures/invalid/no_fallback"
	var broken_digest := Checksum.file_sha256(broken.path_join(StoryLoader.STORY_FILE_NAME))
	var broken_install := StoryPack.install_from_folder(broken, "no_fallback", broken_digest, true)
	checks.check("a verified folder installs", bool(broken_install["ok"]), str(broken_install))

	var refused := Session.load_story("no_fallback")
	var reason := String(refused.get("reason", ""))
	checks.check("a story with a wall no group can get past is refused at load", not bool(refused["ok"]), reason)
	checks.check("...and the refusal is marked for the problem screen", bool(refused.get("refused", false)), str(refused))
	checks.check("...and the reason names the sensor rule", reason.contains("capability"), reason)
	checks.check("...and the reason names the missing fallback", reason.contains("fallback"), reason)
	checks.check("...and the reason names the step", reason.contains("photo"), reason)

	checks.check("removing an installed story clears the folder", LocalStoryStore.remove("no_fallback"))
	checks.check("...and the index", LocalStoryStore.record("no_fallback").is_empty())
	var index_ids: Array = (LocalStoryStore.index().get("installed", {}) as Dictionary).keys()
	checks.check(
		"...and neither fixture is left in the index",
		not index_ids.has("minimal") and not index_ids.has("no_fallback"),
		str(index_ids)
	)


## App versions: the rule that decides whether a story may run on this build at all (ADR-0015).
func _check_app_versions() -> void:
	var here := AppVersion.current()
	checks.check("this build publishes a version AppVersion accepts", AppVersion.is_valid(here), here)
	checks.check_eq("the app and the engine read the same version", App.app_version(), here)

	checks.check_eq("0.1.0 is older than 0.2.0", AppVersion.compare("0.1.0", "0.2.0"), -1)
	checks.check_eq("0.2.0 is newer than 0.1.9", AppVersion.compare("0.2.0", "0.1.9"), 1)
	checks.check_eq("0.10.0 is newer than 0.9.9, so this is not a string sort", AppVersion.compare("0.10.0", "0.9.9"), 1)
	checks.check_eq("the same version is equal", AppVersion.compare("1.4.2", "1.4.2"), 0)
	checks.check("a story that needs an older app is allowed", AppVersion.at_least(here, "0.1.0"))
	checks.check("a story that needs a newer app is not", not AppVersion.at_least(here, "99.0.0"))
	for unusable: String in ["", "1.0", "1.0.0.1", "0.2", "latest", "0.2.0-beta", "0.o.0"]:
		checks.check("'%s' is not an app version" % unusable, not AppVersion.is_valid(unusable))
	checks.check_eq("an unusable version compares as the oldest possible", AppVersion.parse("latest"), PackedInt32Array([0, 0, 0]))

	var raw: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://content/stories/harbour_windows/story.json"))
	checks.check("the bundled story is readable for the version checks", raw is Dictionary)
	if not (raw is Dictionary):
		return
	var data: Dictionary = raw

	var too_old := StoryValidator.validate(data, StoryLoader.SUPPORTED_SCHEMA_VERSIONS, "harbour_windows", "0.0.1")
	checks.check_eq("a story that needs 0.1.0 refuses a build at 0.0.1", too_old.size(), 1)
	checks.check("...and the reason names both versions",
		too_old[0].contains("0.1.0") and too_old[0].contains("0.0.1"), too_old[0])
	checks.check_eq("the same story is fine for this build",
		StoryValidator.validate(data, StoryLoader.SUPPORTED_SCHEMA_VERSIONS, "harbour_windows", here).size(), 0)

	var nonsense := data.duplicate(true)
	nonsense["min_app_version"] = "1"
	var malformed := StoryValidator.validate(nonsense, StoryLoader.SUPPORTED_SCHEMA_VERSIONS, "harbour_windows", here)
	checks.check("a story that publishes a nonsense min_app_version is refused", not malformed.is_empty(), "; ".join(malformed))

	# StoryLoader carries the version through, so nobody has to remember to ask (ADR-0015).
	StoryLoader.clear_cache()
	var old_build := StoryLoader.load_from_dir("res://content/stories/harbour_windows", "en", "0.0.1")
	checks.check("StoryLoader refuses a story this build is too old for",
		not bool(old_build["ok"]), "; ".join(old_build["errors"] as PackedStringArray))
	checks.check("...and says so in a way a screen can act on without reading the sentence",
		bool(old_build.get("needs_app_version", false)), str(old_build.keys()))
	var this_build := StoryLoader.load_from_dir("res://content/stories/harbour_windows", "en", here)
	checks.check("...and the same story loads for this build",
		bool(this_build["ok"]), "; ".join(this_build["errors"] as PackedStringArray))
	StoryLoader.clear_cache()

	# A refusal has to say what could fix it, or the player is left with a reason and nothing to press
	# (ADR-0014, OI-30). The story is installed on purpose: it is the validator that refuses it, so the
	# only thing that could help is a newer app - not a download.
	var too_new_dir := "res://tests/fixtures/invalid/app_version_too_new"
	var too_new_digest := Checksum.file_sha256(too_new_dir.path_join(StoryLoader.STORY_FILE_NAME))
	var too_new_install := StoryPack.install_from_folder(too_new_dir, "app_version_too_new", too_new_digest, true)
	checks.check("a story newer than this app can still be installed",
		bool(too_new_install["ok"]), str(too_new_install))
	var refused := Session.load_story("app_version_too_new")
	var refusal_reason := String(refused.get("reason", ""))
	checks.check("and loading it here refuses", not bool(refused["ok"]), refusal_reason)
	checks.check("...naming the version it needs", refusal_reason.contains("9.9.9"), refusal_reason)
	checks.check_eq("...and marked as the kind a newer app fixes",
		String(refused.get("kind", "")), Session.REFUSAL_APP_VERSION)
	checks.check_eq("...and kept for the screen that shows it",
		String(Session.last_refusal.get("kind", "")), Session.REFUSAL_APP_VERSION)
	var unknown := Session.load_story("not_a_story")
	checks.check_eq("a story this relay has never heard of is a different kind of refusal",
		String(unknown.get("kind", "")), Session.REFUSAL_CATALOG)
	checks.check("removing the fixture clears it", LocalStoryStore.remove("app_version_too_new"))


## The only two methods a relay message may call on a phone (ADR-0015), and the idempotency they give
## the group: two members solving the same clue move the group once, not twice.
func _check_group_facts() -> void:
	if story == null:
		checks.check("group fact checks skipped because the story did not load", false)
		return
	# Deliberately away from the clue: a group fact has to work on a phone that cannot measure anything.
	Sensors.dev_set_position(55.60, 12.10)

	var member := StoryRuntime.new(story)
	member.start()
	checks.check_eq("the phone starts on the entry step", member.current_step_id, "brief")

	var elsewhere := member.complete_step_from_group("windows")
	checks.check("a fact about a step this phone is not standing on is refused",
		not bool(elsewhere["ok"]), String(elsewhere.get("reason", "")))
	checks.check_eq("...and the phone stays where it was", member.current_step_id, "brief")

	var first := member.complete_step_from_group("brief")
	checks.check("a member's solve completes the step here", bool(first["ok"]), String(first.get("reason", "")))
	checks.check_eq("...and the phone lands on the next step", member.current_step_id, "walk_over")

	var completed: Array[String] = member.solved_steps.duplicate()
	var visited := member.history.size()
	# The same clue solved by a second member arrives as a fact about a step this phone has already
	# left: it is refused, which is the whole point - the group moved once.
	var second := member.complete_step_from_group("brief")
	checks.check("a second member solving the same clue does not move this phone again",
		not bool(second["ok"]), String(second.get("reason", "")))
	checks.check("...and it says which step it was about",
		String(second.get("reason", "")).contains("brief"), String(second.get("reason", "")))
	checks.check_eq("...and the step is still completed once", member.solved_steps, completed)
	checks.check_eq("...and the phone did not move twice", member.history.size(), visited)
	checks.check("...and the group's own cursor agrees", member.has_solved("brief"))

	# A group confirmation opens the gate locally, which is what stops a phone at home being stuck
	# behind a group that already confirmed out loud.
	var confirmed := member.confirm_gate_from_group("walk_over")
	checks.check("the group's confirmation opens the authored fallback here", bool(confirmed["ok"]),
		String(confirmed.get("reason", "")))
	checks.check("...and the fallback is recorded on this phone", member.fallback_applied.has("walk_over"),
		str(member.fallback_applied))
	var again := member.confirm_gate_from_group("walk_over")
	checks.check_eq("confirming it a second time changes nothing", String(again.get("reason", "")), "already confirmed")

	var no_fallback := StoryRuntime.new(story)
	no_fallback.start()
	var nothing := no_fallback.confirm_gate_from_group("brief")
	checks.check("a step with no authored fallback cannot be confirmed by the group",
		not bool(nothing["ok"]), String(nothing.get("reason", "")))

	# What the group did is what this phone would have done: same reward, same next step.
	var walked := member.complete_step_from_group("walk_over")
	checks.check("the group's confirmation leads to the puzzle", bool(walked["ok"]), String(walked.get("reason", "")))
	checks.check_eq("...and this phone is standing on it", member.current_step_id, "windows")
	var solved := member.complete_step_from_group("windows")
	checks.check_eq("a member's puzzle solve lands on the next step", member.current_step_id, "code_word")
	checks.check("...and it grants the same item", member.items.has("brass_key"), str(member.items))
	checks.check("...and the same flag", bool(member.flags.get("windows_counted", false)), str(member.flags))

	# The same story walked by a phone that answered everything itself ends in the same place, which
	# is the point of applying facts instead of shipping a cursor around.
	Sensors.dev_teleport_to("custom_house")
	var answered := StoryRuntime.new(story)
	answered.start()
	answered.advance()
	answered.advance()
	answered.submit_answer(9)
	checks.check_eq("the group path and the answering path end on the same step",
		member.current_step_id, answered.current_step_id)
	checks.check_eq("...and they agree about what is solved", member.solved_steps, answered.solved_steps)
	Sensors.dev_set_position(55.60, 12.10)
