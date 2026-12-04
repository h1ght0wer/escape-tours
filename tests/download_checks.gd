extends Node
## Live download checks: a hosted catalog and story packs fetched over real HTTP.
##
## Run with tools/download_smoke.sh, which serves tests/fixtures/remote/ on localhost and passes
##   -- --catalog http://127.0.0.1:<port>/catalog.json
## Running this scene without the flag fails on purpose - there is nothing to fetch.
##
## This is the suite that proves the story-store trust rules (ADR-0014) on the path a story really
## arrives by: a verified loose JSON pack installs, a wrong or missing checksum refuses, an id that
## is not a folder name never builds a path, a file list that climbs out of the folder is refused,
## and a story this build cannot play is refused before it is ever installed - with the reason the
## player will be shown.

const WAIT_LIMIT_S := 30.0
const FIXTURE_PREFIX := "fixture_"

var checks := CheckReport.new("download")
var _outcome: Dictionary = {}


func _ready() -> void:
	_run_checks()


func _run_checks() -> void:
	var url := DevConfig.flag("catalog")
	if url.is_empty():
		print("FAIL  [download] no -- --catalog URL: run this suite with tools/download_smoke.sh")
		get_tree().quit(1)
		return

	_clean_store()

	var fetched := await _download(func() -> Variant: return Catalog.refresh_remote(url))
	checks.check("the hosted catalog was fetched", bool(fetched["ok"]), String(fetched["reason"]))
	if not bool(fetched["ok"]):
		_finish()
		return

	_check_entries()
	await _check_wrong_checksum()
	await _check_good_pack()
	await _check_unplayable_story()
	await _check_missing_pack()
	_check_the_refusal_reaches_the_player()
	_check_no_scratch_leftovers()

	_finish()


# --- What the catalog is allowed to offer ---------------------------------------------------

func _check_entries() -> void:
	var ids := Catalog.story_ids()
	checks.check("the bundled story is still listed", ids.has("harbour_windows"), str(ids))
	checks.check("the remote fixture story is listed", ids.has("fixture_story"), str(ids))
	checks.check(
		"a verified loose pack is offered for download",
		Catalog.is_downloadable("fixture_story"),
		Catalog.entry_problem("fixture_story")
	)
	# A bundled story is not "installed" in the user:// sense, but it must still be playable -
	# otherwise a fresh phone shows a dead story browser with a greyed-out Play button.
	checks.check("the bundled story is playable without any download", Catalog.is_playable("harbour_windows"))
	checks.check("a story this phone does not have is not playable yet", not Catalog.is_playable("fixture_story"))

	var refusals := _refusals()

	# A story the catalog offers and this phone does not have is the one refusal a Download button can
	# actually fix (ADR-0014, OI-30) - and this is the only suite with a real downloadable entry.
	var missing := Session.load_story("fixture_story")
	checks.check("a catalog story this phone does not have is refused rather than opened",
		not bool(missing["ok"]), String(missing.get("reason", "")))
	checks.check_eq("...and the refusal is the kind that offers to fetch it",
		String(missing.get("kind", "")), Session.REFUSAL_DOWNLOAD)

	var traversal := String(refusals.get("../evil", ""))
	checks.check("an id that is not a folder name is refused", refusals.has("../evil"), str(refusals.keys()))
	checks.check("...and the reason says why", traversal.contains("folder name"), traversal)

	var no_digest := String(refusals.get("fixture_no_checksum", ""))
	checks.check("an entry with no published checksum is refused", refusals.has("fixture_no_checksum"))
	checks.check("...and the reason names the checksum", no_digest.contains("checksum_sha256"), no_digest)

	var unsafe_file := String(refusals.get("fixture_bad_path", ""))
	checks.check(
		"a file list that climbs out of the story folder is refused",
		refusals.has("fixture_bad_path") and unsafe_file.contains("unusable file"),
		unsafe_file
	)

	var art := String(refusals.get("fixture_not_json", ""))
	checks.check(
		"a non-JSON file in a files pack is refused, and the author is told about .pck",
		refusals.has("fixture_not_json") and art.contains("JSON only"),
		art
	)

	for story_id: String in refusals:
		checks.check(
			"'%s' is never offered for download" % story_id,
			not Catalog.is_downloadable(story_id),
			Catalog.entry_problem(story_id)
		)


# --- Downloads ------------------------------------------------------------------------------

func _check_wrong_checksum() -> void:
	var result := await _download(func() -> Variant: return Catalog.download_story("fixture_bad_checksum"))
	checks.check("a wrong checksum refuses the download", not bool(result["ok"]), str(result))
	var reason := String(result["reason"])
	checks.check("...and the reason says checksum mismatch", reason.contains("checksum mismatch"), reason)
	checks.check("nothing was installed", not LocalStoryStore.is_installed("fixture_bad_checksum"))
	checks.check(
		"the refusal is recorded for whoever published the catalog",
		_refusals().has("fixture_bad_checksum"),
		str(_refusals().keys())
	)


func _check_good_pack() -> void:
	var result := await _download(func() -> Variant: return Catalog.download_story("fixture_story"))
	checks.check("the good loose JSON pack installs", bool(result["ok"]), String(result["reason"]))
	checks.check("it is registered in the story store", LocalStoryStore.is_installed("fixture_story"))
	checks.check("the browser lists it as installed", Catalog.is_installed("fixture_story"))

	var story_dir := Catalog.story_dir_for("fixture_story")
	checks.check(
		"the story loads from the installed folder, not from res://",
		story_dir == LocalStoryStore.installed_dir("fixture_story"),
		story_dir
	)

	var loaded := Session.load_story("fixture_story")
	checks.check("the installed story validates and loads", bool(loaded["ok"]), String(loaded.get("reason", "")))
	if bool(loaded["ok"]):
		checks.check(
			"its text table arrived with it",
			Session.text("fixture.count").contains("six hundred"),
			Session.text("fixture.count")
		)
		checks.check(
			"a sensor rule with an authored fallback is playable here",
			Session.text("fixture.count.manual").contains("step counter"),
			Session.text("fixture.count.manual")
		)

	var problem := Catalog.entry_problem("fixture_story")
	checks.check("an installed story is not offered for download again", problem.contains("already installed"), problem)


func _check_unplayable_story() -> void:
	var result := await _download(func() -> Variant: return Catalog.download_story("fixture_corrupt"))
	checks.check(
		"a pack whose story has a wall no group can get past is refused",
		not bool(result["ok"]),
		str(result)
	)
	var reason := String(result["reason"])
	checks.check("...and the reason names the sensor rule", reason.contains("capability"), reason)
	checks.check("...and it names the missing fallback", reason.contains("fallback"), reason)
	checks.check("the story was never installed", not LocalStoryStore.is_installed("fixture_corrupt"))
	var recorded := String(_refusals().get("fixture_corrupt", ""))
	checks.check(
		"the refusal is recorded with the same sentence the player sees",
		recorded.contains("will not play"),
		recorded
	)


func _check_missing_pack() -> void:
	var result := await _download(func() -> Variant: return Catalog.download_story("fixture_missing_pack"))
	checks.check("a pack that is not there fails", not bool(result["ok"]), str(result))
	checks.check(
		"...and the reason reports the http status",
		String(result["reason"]).contains("404"),
		String(result["reason"])
	)
	checks.check(
		"no half-fetched pack is left in scratch",
		not FileAccess.file_exists("user://tmp/fixture_missing_pack.pck"),
		"user://tmp/fixture_missing_pack.pck"
	)


# --- The player has to be told (ADR-0009, ADR-0014) -----------------------------------------

func _check_the_refusal_reaches_the_player() -> void:
	var loaded := Session.load_story("../evil")
	checks.check("an unusable story id is refused instead of opened", not bool(loaded["ok"]))
	checks.check(
		"...and the refusal is marked for the problem screen",
		bool(loaded.get("refused", false)),
		str(loaded)
	)
	checks.check("...and there is a sentence to show", not String(loaded["reason"]).is_empty())
	checks.check("Session keeps the last problem for the logs", not Session.last_problem.is_empty(), Session.last_problem)


func _check_no_scratch_leftovers() -> void:
	var leftovers: PackedStringArray = []
	var dir := DirAccess.open("user://tmp")
	if dir != null:
		dir.list_dir_begin()
		var entry := dir.get_next()
		while not entry.is_empty():
			if entry.begins_with(FIXTURE_PREFIX):
				leftovers.append(entry)
			entry = dir.get_next()
		dir.list_dir_end()
	checks.check(
		"no download scratch survives the run (the fetched catalog itself is kept)",
		leftovers.is_empty(),
		", ".join(leftovers)
	)


# --- Helpers -------------------------------------------------------------------------------

## Runs an action that starts a Catalog download, waits for download_finished(), and answers
## {"ok": bool, "reason": String, "story_id": String}. A download that never started answers with
## the start failure instead, because no finished signal is coming for it.
func _download(action: Callable) -> Dictionary:
	_outcome = {}
	var handler := func(story_id: String, ok: bool, reason: String) -> void:
		_outcome = {"story_id": story_id, "ok": ok, "reason": reason}
	Catalog.download_finished.connect(handler)

	var started: Variant = action.call()
	if started is Dictionary and not bool((started as Dictionary).get("ok", true)):
		Catalog.download_finished.disconnect(handler)
		return started as Dictionary

	var deadline := Time.get_unix_time_from_system() + WAIT_LIMIT_S
	while _outcome.is_empty() and Time.get_unix_time_from_system() < deadline:
		await get_tree().process_frame
	Catalog.download_finished.disconnect(handler)

	if _outcome.is_empty():
		return {"ok": false, "reason": "the download never finished within %ds" % int(WAIT_LIMIT_S), "story_id": ""}
	return _outcome


func _refusals() -> Dictionary:
	var found: Dictionary = {}
	for record: Dictionary in Catalog.rejected_entries():
		found[String(record.get("id", ""))] = String(record.get("reason", ""))
	return found


func _clean_store() -> void:
	for story_id: String in LocalStoryStore.installed_ids():
		if story_id.begins_with(FIXTURE_PREFIX):
			Catalog.remove_installed(story_id)


func _finish() -> void:
	_clean_store()
	if checks.report() == 0:
		get_tree().quit(0)
		return
	Log.save_to_file()
	get_tree().quit(1)