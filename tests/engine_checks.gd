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
	_check_save_shapes()
	_check_codes()
	_check_validator_rules()
	_check_story_store_rules()
	_check_provisional_packs()
	_check_app_versions()
	_check_platform_declarations()
	_check_group_facts()
	_check_debug_sensor_inputs()
	await _check_run_logs()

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

	# The inverse of `distance_m`, which the debug sensor inputs need: a nudge is a distance, so it
	# has to be produced by the same earth maths a gate measures with.
	var start := Vector2(55.69065, 12.57221)
	var north := GeoMath.destination_lat_lon(start.x, start.y, 0.0, 111.32)
	checks.check("111 m north changes the latitude by about 0.001", absf(north.x - 55.69165) < 0.0002, str(north))
	checks.check("...and the longitude stays where it was", absf(north.y - start.y) < 0.000001, str(north))
	var east := GeoMath.destination_lat_lon(start.x, start.y, 90.0, 100.0)
	checks.check("100 m east leaves the latitude alone", absf(east.x - start.x) < 0.000001, str(east))
	var measured := GeoMath.distance_m(start.x, start.y, east.x, east.y)
	checks.check("a 100 m step measures as 100 m", absf(measured - 100.0) < 0.5, "got %f m" % measured)
	var back := GeoMath.destination_lat_lon(east.x, east.y, 270.0, 100.0)
	var round_trip := GeoMath.distance_m(start.x, start.y, back.x, back.y)
	checks.check("the opposite bearing walks back to the start", round_trip < 0.5, "got %f m" % round_trip)
	checks.check_eq("zero metres does not move the phone", GeoMath.destination_lat_lon(start.x, start.y, 45.0, 0.0), start)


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

	# A dev aid is allowed to offer "stand at <place>" for the story that is loaded, because the story
	# names its places - which is what keeps a developer tool from hardcoding one story's targets.
	var story_targets: PackedStringArray = story.target_ids()
	checks.check("a story names the places it gates on", story_targets.has("custom_house"), str(story_targets))
	checks.check("...including the place a clue points at", story_targets.has("harbour_clock"), str(story_targets))
	checks.check("...without repeats", story_targets.size() == 2, str(story_targets))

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
	# The typed filter is per-character where normalize() is all-or-nothing: a stray
	# character is dropped and the rest of what was typed survives (code review, June 2026).
	checks.check_eq("the typed filter keeps valid characters and drops the rest", RoomCode.filter_typed("abc 123-def"), "ABC23DEF")
	checks.check_eq("the typed filter uppercases", RoomCode.filter_typed("ab"), "AB")
	checks.check_eq("the typed filter keeps a valid code intact", RoomCode.filter_typed("ABCDEF"), "ABCDEF")
	checks.check_eq("the typed filter of an invalid code is still joinable-shaped", RoomCode.filter_typed(RoomCode.generate()).length(), RoomCode.LENGTH)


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


## What the export presets promise a phone, checked against what the permission layer declares
## (docs/sensors_and_permissions.md, OI-04). `PermissionFlow` owns the mapping from a gameplay
## capability to the manifest entries and Info.plist keys the shipped app must carry; a preset that
## does not declare them means the app never asks, and a gated clue silently falls back to
## `manual_confirm`. Android's preset is the only source of its manifest. On iOS the keys arrive either
## through Godot's own preset options or through `application/additional_plist_content` - the location
## key is the second kind, because this engine build has no preset option for it. When an iOS sensor
## plugin lands, the plist keys move into its `.gdip` and this check follows them there.
const IOS_PLIST_FROM_PRESET_OPTION := {
	"NSCameraUsageDescription": "privacy/camera_usage_description",
	"NSMicrophoneUsageDescription": "privacy/microphone_usage_description",
	"NSPhotoLibraryUsageDescription": "privacy/photolibrary_usage_description",
}


## The options block of the preset that exports for `platform`, flattened to a Dictionary.
func _preset_options(cfg: ConfigFile, platform: String) -> Dictionary:
	for section: String in cfg.get_sections():
		if not section.begins_with("preset.") or section.ends_with(".options"):
			continue
		if String(cfg.get_value(section, "platform", "")) != platform:
			continue
		var options: Dictionary = {}
		for key: String in cfg.get_section_keys(section):
			options[key] = cfg.get_value(section, key)
		var options_section: String = section + ".options"
		for key: String in cfg.get_section_keys(options_section):
			options[key] = cfg.get_value(options_section, key)
		return options
	return {}


func _check_platform_declarations() -> void:
	var cfg := ConfigFile.new()
	var err := cfg.load("res://export_presets.cfg")
	checks.check_eq("export_presets.cfg loads for the platform declaration checks", err, OK)
	if err != OK:
		return

	var android: Dictionary = _preset_options(cfg, "Android")
	var ios: Dictionary = _preset_options(cfg, "iOS")
	checks.check("an Android export preset exists with an options block", not android.is_empty())
	checks.check("an iOS export preset exists with an options block", not ios.is_empty())
	if android.is_empty() or ios.is_empty():
		return

	var declared: Array = []
	for permission: String in PermissionFlow.PERMISSIONS:
		declared.append(permission)

	for entry: String in PermissionFlow.android_permissions_for(declared):
		var option := "permissions/" + entry.to_lower().replace("android.permission.", "")
		checks.check("the Android preset declares %s" % entry, bool(android.get(option, false)), option)

	var plist_keys: PackedStringArray = PermissionFlow.ios_plist_keys_for(declared)
	checks.check("the permission layer names the iOS keys it needs", not plist_keys.is_empty(),
		", ".join(plist_keys))
	var injected := String(ios.get("application/additional_plist_content", ""))
	for key: String in plist_keys:
		if IOS_PLIST_FROM_PRESET_OPTION.has(key):
			var option := String(IOS_PLIST_FROM_PRESET_OPTION[key])
			checks.check("the iOS preset says what %s is used for" % key,
				not String(ios.get(option, "")).is_empty(), option)
		else:
			checks.check("the iOS preset injects %s into Info.plist" % key,
				injected.contains("<key>%s</key>" % key), "additional_plist_content")

	# An empty bundle id or team id is not a warning in the exporter, it is a failed export. CI builds
	# against a placeholder team id because it has no Apple account (docs/ops/running_locally.md).
	checks.check("the iOS preset has a bundle identifier",
		not String(ios.get("application/bundle_identifier", "")).is_empty())
	checks.check("the iOS preset has a team id, even a placeholder one",
		not String(ios.get("application/app_store_team_id", "")).is_empty())
	checks.check("the iOS preset exports the Xcode project instead of asking for an archive",
		bool(ios.get("application/export_project_only", false)), "export_project_only")
	checks.check("the iOS preset exports into a folder named for an Xcode project",
		String(ios.get("export_path", "")).ends_with(".xcode.project"), String(ios.get("export_path", "")))

	# The version a phone reports is the version a story gates on (ADR-0015).
	var here := App.app_version()
	checks.check_eq("the Android preset reports this app version", String(android.get("version/name", "")), here)
	checks.check_eq("the iOS preset reports this app version", String(ios.get("application/short_version", "")), here)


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


## The debug sensor inputs the PC prototype is played with: the command-line and environment seeds,
## the aids the play screen's debug panel calls, what a gate then measures, and the rule that none of
## them do anything once the device itself answers GPS (guidelines §8). Last in the suite because it
## moves the simulated position and switches providers around.
func _check_debug_sensor_inputs() -> void:
	var house := TargetRegistry.get_target("custom_house")
	checks.check("the bundled target has coordinates to test against", not house.is_empty(), str(house))

	_check_debug_position_parser()
	_check_debug_environment_seeds()
	_check_debug_aids_and_gates()
	_check_debug_aids_refused_on_real_sensors()


func _check_debug_position_parser() -> void:
	var plain: Dictionary = DevConfig.parse_position("55.69065,12.57221")
	checks.check("a coordinate pair parses", bool(plain.get("ok", false)), str(plain))
	checks.check_eq("parsed latitude", float(plain.get("latitude", 0.0)), 55.69065)
	checks.check_eq("parsed longitude", float(plain.get("longitude", 0.0)), 12.57221)
	checks.check_eq("no accuracy given means unset rather than zero", float(plain.get("accuracy_m", 0.0)), -1.0)

	var spaced: Dictionary = DevConfig.parse_position(" 55.69065 , 12.57221 , 40 ")
	checks.check("spacing is tolerated", bool(spaced.get("ok", false)), str(spaced))
	checks.check_eq("...and an accuracy is read when given", float(spaced.get("accuracy_m", 0.0)), 40.0)

	# A mistyped coordinate must be refused, not moved to somewhere plausible: a desk test that
	# silently lands 400 m from the clue passes a clue the group never reached.
	for bad: String in ["", "55.69065", "lat,lon", "55.69065,12.57221,none", "91,12.57221", "55.69065,181", "1,2,3,4"]:
		var refused: Dictionary = DevConfig.parse_position(bad)
		checks.check("'%s' is refused with a reason" % bad,
			not bool(refused.get("ok", false)) and not String(refused.get("reason", "")).is_empty(), str(refused))


func _check_debug_environment_seeds() -> void:
	OS.set_environment(DevConfig.GPS_ENV, "55.69065,12.57221,20")
	var from_env: Dictionary = DevConfig.debug_position()
	checks.check("the environment seeds the simulated position", bool(from_env.get("ok", false)), str(from_env))
	checks.check_eq("...including its accuracy", float(from_env.get("accuracy_m", 0.0)), 20.0)
	OS.set_environment(DevConfig.GPS_ENV, "")
	checks.check("no seed at all is a reason rather than a failure", not bool(DevConfig.debug_position().get("ok", false)))

	OS.set_environment(DevConfig.NO_GPS_ENV, "1")
	checks.check("the environment can ask for no fix", DevConfig.debug_no_fix())
	OS.set_environment(DevConfig.NO_GPS_ENV, "")
	checks.check("...and unset leaves the fix on", not DevConfig.debug_no_fix())

	OS.set_environment(DevConfig.STEPS_ENV, "1200")
	checks.check_eq("steps can be seeded too", DevConfig.debug_steps(), 1200)
	OS.set_environment(DevConfig.STEPS_ENV, "")
	checks.check_eq("...and unset steps stay unset", DevConfig.debug_steps(), -1)

	OS.set_environment(DevConfig.HEADING_ENV, "400")
	checks.check_eq("a heading is wrapped rather than refused", DevConfig.debug_heading(), 40.0)
	OS.set_environment(DevConfig.HEADING_ENV, "")
	checks.check("no heading given is not zero degrees", is_nan(DevConfig.debug_heading()))


func _check_debug_aids_and_gates() -> void:
	var house := TargetRegistry.get_target("custom_house")
	checks.check("the position can be set by hand", Sensors.dev_set_position(
		float(house["latitude"]), float(house["longitude"]), 0.0), Sensors.summary())
	var reading := Sensors.current_location()
	checks.check("the reading reports the position that was set",
		bool(reading.get("ok", false)) and is_equal_approx(float(reading.get("latitude", 0.0)), float(house["latitude"])), str(reading))
	checks.check_eq("...and the accuracy that was set", float(reading.get("accuracy_m", -1.0)), 0.0)
	checks.check_eq("...from the simulated provider", String(reading.get("source", "")), "mock")
	checks.check("standing on the place opens its gate", bool(Sensors.inside_radius("custom_house", 60.0).get("ok", false)))
	checks.check("an out-of-range coordinate is refused", not Sensors.dev_set_position(180.0, 12.57, 0.0), Sensors.summary())

	var moved := Sensors.dev_nudge(0.0, 300.0)
	var walked := Sensors.distance_to_target("custom_house")
	checks.check("walking 300 m east moves the phone 300 m", moved and absf(walked - 300.0) < 5.0, "got %f m" % walked)
	var sharp := Sensors.inside_radius("custom_house", 60.0)
	checks.check("and the gate is closed again", not bool(sharp.get("ok", false)), str(sharp))
	checks.check_eq("...with the distance it measured", bool(sharp.get("available", false)), true)

	# The widening a real phone needs: a 60 m clue indoors is not worth 300 m of certainty. The half
	# of the reported accuracy is what the gate widens by, so the panel can prove which radius won.
	var here := Sensors.current_location()
	checks.check("the reported accuracy can be set", Sensors.dev_set_position(
		float(here["latitude"]), float(here["longitude"]), 700.0))
	var generous := Sensors.inside_radius("custom_house", 60.0)
	checks.check("a 700 m accuracy widens a 60 m gate", bool(generous.get("ok", false)), str(generous))
	checks.check_eq("...and says which radius it used", float(generous.get("effective_radius_m", 0.0)), 410.0)
	var sharp_again := Sensors.current_location()
	Sensors.dev_set_position(float(sharp_again["latitude"]), float(sharp_again["longitude"]), 0.0)

	_check_debug_no_fix()
	_check_debug_heading_and_steps()
	_check_debug_saved_position()


func _check_debug_no_fix() -> void:
	checks.check("the simulated fix can be switched off", Sensors.dev_set_fix(false), Sensors.summary())
	var starved := Sensors.inside_radius("custom_house", 60.0)
	checks.check_eq("...so the gate is unmeasurable rather than merely false", bool(starved.get("available", false)), false)
	checks.check("...and says why in words a screen can show", not String(starved.get("reason", "")).is_empty(), str(starved))

	var gate: Dictionary = StoryConditions.evaluate(
		{"inside_radius": {"target": "custom_house", "radius_m": 60.0}}, {})
	var unavailable: PackedStringArray = gate.get("unavailable", PackedStringArray())
	var unmet: PackedStringArray = gate.get("unmet", PackedStringArray())
	checks.check("an unmeasurable gate lands in unavailable and not in unmet",
		unavailable.size() == 1 and unmet.is_empty(), str(gate))
	var stale := Sensors.current_location()
	checks.check("the last good reading is not kept alive", not bool(stale.get("ok", false)), str(stale))

	checks.check("and the fix comes back", Sensors.dev_set_fix(true))
	var walked := Sensors.distance_to_target("custom_house")
	checks.check("...at the place it was switched off at", walked > 250.0 and walked < 350.0, "got %f m" % walked)


func _check_debug_heading_and_steps() -> void:
	checks.check("the simulated compass can be turned to face the clue", Sensors.dev_face_target("custom_house"))
	var facing := Sensors.relative_bearing("custom_house")
	checks.check_eq("...so a device heading is available", bool(facing.get("has_device_heading", false)), true)
	checks.check("...and the turn to face it is zero", absf(float(facing.get("turn_degrees", 999.0))) < 1.0, str(facing))
	checks.check("an unknown place cannot be faced", not Sensors.dev_face_target("definitely_not_a_target"))

	checks.check("a heading can be set directly", Sensors.dev_set_heading(90.0))
	var heading := Sensors.heading()
	checks.check_eq("...and read back", float(heading.get("degrees", -1.0)), 90.0)
	var turned := Sensors.relative_bearing("custom_house")
	checks.check("which is what a facing clue is measured against",
		absf(float(turned.get("turn_degrees", 999.0))) > 1.0, str(turned))

	checks.check("steps can be set", Sensors.dev_set_steps(4321))
	checks.check_eq("...and read back", int(Sensors.steps().get("count", -1)), 4321)
	checks.check("steps advance in whole presses",
		Sensors.dev_advance_steps(100) and int(Sensors.steps().get("count", -1)) == 4421, str(Sensors.steps()))
	checks.check("steps can be put back to zero",
		Sensors.dev_set_steps(0) and int(Sensors.steps().get("count", -1)) == 0, str(Sensors.steps()))


func _check_debug_saved_position() -> void:
	var where := Sensors.current_location()
	var saved: Dictionary = Sensors.dev_save_sim_config()
	checks.check("the simulated position can be remembered", bool(saved.get("ok", false)), str(saved))
	checks.check("...in the file the next run reads", FileAccess.file_exists("user://dev_sensors.json"), str(saved))

	# A provider built the way a new run builds one is what proves the file is a starting position and
	# not just a receipt: same coordinates, same reported accuracy.
	var next_run := MockSensorProvider.new()
	var starts_at := next_run.location()
	checks.check("a new run starts at the remembered position",
		bool(starts_at.get("ok", false))
		and is_equal_approx(float(starts_at.get("latitude", 0.0)), float(where.get("latitude", 999.0)))
		and is_equal_approx(float(starts_at.get("longitude", 0.0)), float(where.get("longitude", 999.0))),
		str(starts_at))
	checks.check_eq("...with the accuracy it had", float(starts_at.get("accuracy_m", -2.0)), float(where.get("accuracy_m", -1.0)))
	var steps_next := next_run.steps()
	checks.check_eq("...and the step count it had", int(steps_next.get("count", -1)), int(Sensors.steps().get("count", -2)))

	var cleared: Dictionary = Sensors.dev_clear_sim_config()
	checks.check("...and forgotten again",
		bool(cleared.get("ok", false)) and not FileAccess.file_exists("user://dev_sensors.json"), str(cleared))
	var nothing_to_clear: Dictionary = Sensors.dev_clear_sim_config()
	checks.check("forgetting twice says there was nothing to forget", not bool(nothing_to_clear.get("ok", false)), str(nothing_to_clear))


## The rule that keeps every aid above honest: on a device that answers GPS itself a dev aid returns
## false, and a gate reports that it cannot be answered. This is the state a phone is in with the
## simulated sensors switched off, which is why `-- --real-sensors` on a laptop proves something.
func _check_debug_aids_refused_on_real_sensors() -> void:
	Settings.set_value("use_mock_sensors", false)
	checks.check("the simulated provider is gone when the setting is switched off", not Sensors.can_answer("gps"), Sensors.summary())
	checks.check("no dev aid pretends to move it", not Sensors.dev_set_position(55.69065, 12.57221, 0.0), Sensors.summary())
	checks.check("...not the nudging one", not Sensors.dev_nudge(10.0, 0.0))
	checks.check("...not the teleport one", not Sensors.dev_teleport_to("custom_house"))
	checks.check("...not the fix switch", not Sensors.dev_set_fix(true))
	checks.check("...not the compass", not Sensors.dev_face_target("custom_house"))
	var unanswerable := Sensors.inside_radius("custom_house", 60.0)
	checks.check_eq("and a gate reports it cannot be answered at all", bool(unanswerable.get("available", false)), false)
	checks.check("which is the state a step's authored fallback exists for",
		not String(unanswerable.get("reason", "")).is_empty(), str(unanswerable))

	Settings.set_value("use_mock_sensors", true)
	checks.check("the simulated provider comes back when the setting does", Sensors.can_answer("gps"), Sensors.summary())
	checks.check("and the dev aids answer again", Sensors.dev_teleport_to("custom_house"))
	checks.check("so a gate can be measured again", bool(Sensors.inside_radius("custom_house", 60.0).get("ok", false)))


## OI-17: a save names the shape it is written in. An older shape is migrated, a newer one is refused, a
## broken one is refused with a reason, and nothing an app does on its own - a pause, a quit, a solved step -
## is allowed to overwrite a file this build cannot read.
func _check_save_shapes() -> void:
	const story_id := "save_shape_checks"
	var path := SaveStore.save_path(story_id)
	var state := {
		"story_id": story_id,
		"step_id": "code_word",
		"flags": {"seen_door": true},
		"items": ["brass_key"],
		"solved": ["harbour_entry"],
		"tries": {"harbour_entry": 1},
		"history": ["harbour_entry"],
		"fallback_applied": {},
		"finished": false,
	}
	var progress := {"solved": 1, "total": 3, "wrong_answers": 0, "hints_used": 0}
	SaveStore.clear_save(story_id)

	checks.check("a save written by this build is written", SaveStore.save_progress(story_id, state, progress))
	var current := SaveStore.read_save(story_id)
	checks.check("a v1 save reads back", bool(current["ok"]), String(current.get("reason", "")))
	checks.check_eq("...naming the shape this app writes", int(current["schema_version"]), SaveStore.SCHEMA_VERSION)
	checks.check("...with the items it saved",
		((current["state"] as Dictionary).get("items", []) as Array).has("brass_key"), str(current["state"]))
	checks.check("...and the progress counters it saved",
		int((current["progress"] as Dictionary).get("solved", 0)) == 1, str(current["progress"]))

	# A file written before a save named its own version: the same shape with the field missing. This is the
	# upgrade case - a phone keeps the saves it already has.
	_write_raw_save(story_id, JSON.stringify({
		"story_id": story_id, "saved_at": 1700000000.0, "state": state,
	}))
	var legacy := SaveStore.read_save(story_id)
	checks.check("a save without a version is migrated rather than refused", bool(legacy["ok"]), String(legacy.get("reason", "")))
	checks.check_eq("...and is reported at the shape this app writes", int(legacy["schema_version"]), SaveStore.SCHEMA_VERSION)
	checks.check("...keeping the state it does hold",
		((legacy["state"] as Dictionary).get("items", []) as Array).has("brass_key"), str(legacy["state"]))
	checks.check("...filling the field that file never wrote", (legacy["progress"] as Dictionary) is Dictionary)
	checks.check_eq("...and reading a JSON number as the number the shape asks for", int(legacy["saved_at"]), 1700000000)

	# Newer than this app: refused, reported by both versions, and left exactly where it was.
	_write_raw_save(story_id, JSON.stringify({
		"schema_version": SaveStore.SCHEMA_VERSION + 1,
		"story_id": story_id,
		"saved_at": 1700000000,
		"state": state,
		"progress": progress,
		"somewhere_newer": {"kept": true},
	}))
	var newer := SaveStore.read_save(story_id)
	checks.check("a save from a newer shape is refused", not bool(newer["ok"]), str(newer))
	checks.check("...saying it is the newer one", String(newer["reason"]).contains("newer"), String(newer.get("reason", "")))
	checks.check("an automatic save refuses to overwrite it", not SaveStore.save_progress(story_id, state, progress))
	checks.check("...so the newer file is still on disk", FileAccess.file_exists(path))
	var untouched: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	checks.check_eq("...still at its own version", int((untouched as Dictionary).get("schema_version", 0)), SaveStore.SCHEMA_VERSION + 1)
	checks.check("...still carrying the field this build does not know",
		(untouched as Dictionary).has("somewhere_newer"), str(untouched))



	# A file that is not a save at all.
	_write_raw_save(story_id, "{ this was never JSON")
	var broken := SaveStore.read_save(story_id)
	checks.check("a corrupt save is refused", not bool(broken["ok"]), str(broken))
	checks.check("...with a reason that says what is wrong",
		String(broken["reason"]).contains("JSON"), String(broken.get("reason", "")))
	checks.check("a corrupt save is still listed, so the app can say why it will not resume",
		SaveStore.has_save(story_id))
	checks.check("and the runtime-facing read returns nothing for it", SaveStore.load_progress(story_id).is_empty())
	checks.check("an automatic save refuses to overwrite a corrupt save", not SaveStore.save_progress(story_id, state, progress))
	checks.check("...leaving it for whoever can read it", FileAccess.file_exists(path))

	_write_raw_save(story_id, "")
	var empty_save := SaveStore.read_save(story_id)
	checks.check("an empty save is refused rather than resumed as a fresh story", not bool(empty_save["ok"]))
	checks.check("...saying it is empty", String(empty_save["reason"]).contains("empty"), String(empty_save.get("reason", "")))

	# A field of the wrong kind is not a shape this app can fill in.
	_write_raw_save(story_id, JSON.stringify({
		"schema_version": SaveStore.SCHEMA_VERSION,
		"story_id": story_id,
		"saved_at": 1700000000,
		"state": "not an object",
		"progress": {},
	}))
	var misshapen := SaveStore.read_save(story_id)
	checks.check("a save with the wrong kind of field is refused", not bool(misshapen["ok"]), str(misshapen))
	checks.check("...naming the field", String(misshapen["reason"]).contains("state"), String(misshapen.get("reason", "")))

	# And a file that belongs to a different story is not this story's save, whatever it says inside.
	_write_raw_save(story_id, JSON.stringify({
		"schema_version": SaveStore.SCHEMA_VERSION,
		"story_id": "some_other_story",
		"saved_at": 1700000000,
		"state": {},
		"progress": {},
	}))
	var mismatched := SaveStore.read_save(story_id)
	checks.check("a save naming another story is refused", not bool(mismatched["ok"]), str(mismatched))
	checks.check("...naming both stories",
		String(mismatched["reason"]).contains("some_other_story") and String(mismatched["reason"]).contains(story_id),
		String(mismatched.get("reason", "")))

	SaveStore.clear_save(story_id)
	checks.check("a cleared save stops blocking its own story", SaveStore.save_progress(story_id, state, progress))
	checks.check("...which is what the discard button on the problem screen is for", SaveStore.has_save(story_id))
	SaveStore.clear_save(story_id)


func _write_raw_save(story_id: String, text: String) -> void:
	var file := FileAccess.open(SaveStore.save_path(story_id), FileAccess.WRITE)
	if file == null:
		push_warning("check could not write %s" % SaveStore.save_path(story_id))
		return
	file.store_string(text)
	file.close()


## OI-20: the log writes itself. A crash is precisely the run that cannot ask for a log, so `Log` keeps a
## rolling `user://logs/run-<n>.log` that it rewrites on a timer and on any error, and keeps the last few
## runs so the one before a crash is still readable.
func _check_run_logs() -> void:
	checks.check("this run opened its own log file", not Log.run_log_path().is_empty(), Log.run_log_path())
	checks.check("...and the file is there without anyone asking for it", FileAccess.file_exists(Log.run_log_path()))
	var opened := FileAccess.get_file_as_string(Log.run_log_path())
	checks.check("...and it says which run it is", opened.contains("# run "), opened.substr(0, 48))

	Log.warn("a warning the run log has to hold", "checks")
	checks.check("flush_to_run_log writes what the ring buffer holds", Log.flush_to_run_log())
	var written := FileAccess.get_file_as_string(Log.run_log_path())
	checks.check("...including the line logged a moment ago",
		written.contains("a warning the run log has to hold"), written.substr(0, 80))

	Log.error("an error that flushed itself", "checks")
	checks.check("an error reaches the run log without anyone asking",
		FileAccess.get_file_as_string(Log.run_log_path()).contains("an error that flushed itself"),
		Log.run_log_path())

	# The timer half is what a crash is measured against, so it has to be proven rather than assumed. The
	# interval is shortened here instead of every CI run waiting out FLUSH_SECONDS.
	Log.set_flush_interval(0.05)
	Log.info("a line the periodic flush has to write on its own", "checks")
	await get_tree().create_timer(0.4).timeout
	checks.check("the periodic flush writes without being asked",
		FileAccess.get_file_as_string(Log.run_log_path()).contains("a line the periodic flush has to write"),
		"interval %f s" % Log.flush_seconds)
	Log.set_flush_interval(Log.FLUSH_SECONDS)

	# Rolling: the last few runs survive, nothing older is left behind, and a new run never reuses a number.
	for _run in range(Log.MAX_RUN_LOGS + 2):
		Log.begin_run()
	var files := Log.run_log_files()
	checks.check("only the last few runs keep a log", files.size() <= Log.MAX_RUN_LOGS, str(files))
	checks.check("...and the newest is the one being written now",
		not files.is_empty() and files[files.size() - 1] == Log.run_log_path(), str(files))
	var current_number := int(Log.run_log_path().get_file().trim_prefix(Log.RUN_LOG_PREFIX).get_basename())
	var next_path := Log.begin_run()
	var next_number := int(next_path.get_file().trim_prefix(Log.RUN_LOG_PREFIX).get_basename())
	checks.check("...and a new run takes the number after the newest one",
		next_number == current_number + 1, "%d then %d" % [current_number, next_number])

	checks.check("the diagnostics export still writes latest.log when asked",
		Log.save_to_file() and FileAccess.file_exists(Log.LOG_FILE), Log.LOG_FILE)

	# No scratch left behind for a developer who runs this suite directly rather than through
	# `tools/run_checks.sh`, which gets a profile of its own and throws it away.
	for path: String in Log.run_log_files():
		DirAccess.remove_absolute(path)
	checks.check("and the check leaves no run logs behind", Log.run_log_files().is_empty(), str(files))



## OI-28: a mounted story pack is provisional, and the app stops treating it as a story once the file it was
## mounted from is gone. A real `.pck` cannot be built in this environment (no export templates - that is
## OI-27), so the mount is recorded exactly as `load_pack()` records it and the pack file stands in for one:
## what the rule reads is whether a pack answers for the mount, not what is inside it.
func _check_provisional_packs() -> void:
	const story_id := "pack_mount_checks"
	var pack := LocalStoryStore.pack_path(story_id)
	var story_dir := LocalStoryStore.installed_dir(story_id)
	# A mounted pack reads from where the pack put its content, not from the store's installed folder -
	# `res://content/stories/<id>` in a real mount. Scratch stands in for that, so this check cannot mistake
	# "the mount is gone" for "the installed folder is gone", which is a different fact.
	var mounted_dir := "user://tmp/%s" % story_id
	StoryPack.unload(story_id)
	LocalStoryStore.remove(story_id)
	# The store's folders only exist once something has been installed, and this check writes into them
	# before anything has been.
	LocalStoryStore.ensure_root()
	DirAccess.make_dir_recursive_absolute(LocalStoryStore.PACK_DIR)
	DirAccess.make_dir_recursive_absolute(mounted_dir)
	_write_file(pack, "stands in for a pack: no export templates exist to build one (OI-27)")
	_write_file(mounted_dir.path_join(StoryLoader.STORY_FILE_NAME), JSON.stringify({"id": story_id, "title": story_id}))

	checks.check("a mount needs a pack file to answer for it", StoryPack.record_mount(story_id, mounted_dir))
	checks.check("and the mount is usable while that file is there", StoryPack.is_mounted_usable(story_id))
	checks.check_eq("so the catalog answers with the mounted folder", Catalog.story_dir_for(story_id), mounted_dir)
	checks.check("and counts the story as installed", Catalog.is_installed(story_id))

	# The pack file goes - which is what `LocalStoryStore.remove()` and `StoryPack.unload()` already do for a
	# story a player removes - and res:// keeps showing the mounted folder until the app restarts.
	DirAccess.remove_absolute(pack)
	checks.check("with the pack file gone the mount is provisional", not StoryPack.is_mounted_usable(story_id))
	checks.check_eq("so the catalog refuses to name a path it cannot back", Catalog.story_dir_for(story_id), "")
	checks.check("...and forgets the mount while it refuses", StoryPack.loaded_pack_dir(story_id).is_empty(), StoryPack.loaded_pack_dir(story_id))
	checks.check("...and no longer calls the story installed", not Catalog.is_installed(story_id))
	checks.check("a mount with nothing behind it is refused rather than remembered",
		not StoryPack.record_mount(story_id, mounted_dir), mounted_dir)

	# The other half: a story the store had, whose folder disappears under the entry list.
	_write_file(pack, "stands in for a pack")
	DirAccess.make_dir_recursive_absolute(story_dir.path_join("text"))
	_write_file(story_dir.path_join(StoryLoader.STORY_FILE_NAME), JSON.stringify({"id": story_id, "title": story_id}))
	var digest := Checksum.file_sha256(story_dir.path_join(StoryLoader.STORY_FILE_NAME))
	checks.check("the store registers the story", LocalStoryStore.register(story_id, digest, 1, ""))
	Catalog.refresh()
	checks.check("and the catalog lists it", Catalog.story_ids().has(story_id), str(Catalog.story_ids()))
	checks.check("removing it takes the folder, the pack and the index record", LocalStoryStore.remove(story_id))
	var dropped := Catalog.reap_gone_stories()
	checks.check("the listing drops the story whose folder is gone", dropped.has(story_id), str(dropped))
	checks.check("...and does not list it any more", not Catalog.story_ids().has(story_id), str(Catalog.story_ids()))
	var named_reason := ""
	for refusal: Dictionary in Catalog.rejected_entries():
		if String(refusal.get("id", "")) == story_id:
			named_reason = String(refusal.get("reason", ""))
	checks.check("...saying why, where the story browser shows refusals", named_reason.contains("no longer on disk"), named_reason)

	StoryPack.unload(story_id)
	LocalStoryStore.remove(story_id)
	if FileAccess.file_exists(pack):
		DirAccess.remove_absolute(pack)
	LocalStoryStore.remove_tree(mounted_dir)
	checks.check("and the check leaves nothing behind", not LocalStoryStore.is_installed(story_id))


func _write_file(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		push_warning("check could not write %s" % path)
		return
	file.store_string(text)
	file.close()

