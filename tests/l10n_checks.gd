extends Node
## Localisation checks: the CSV really got imported, both locales resolve, and no screen
## asks for a key that has no translation row.
##
## Run with: tools/run_checks.sh

var checks := CheckReport.new("l10n")


func _ready() -> void:
	_check_translations_loaded()
	_check_screen_keys()
	_check_placeholders_match()
	_check_permission_rows()

	if checks.report() == 0:
		get_tree().quit(0)
		return
	get_tree().quit(1)


func _check_translations_loaded() -> void:
	var loaded: PackedStringArray = TranslationServer.get_loaded_locales()
	checks.check("l10n/ui.csv was imported as translations", loaded.has("en") and loaded.has("da"), str(loaded))

	TranslationServer.set_locale("en")
	checks.check_eq("English resolves", TranslationServer.tr("MENU_PLAY_STORIES"), "Play a story")
	TranslationServer.set_locale("da")
	checks.check_eq("Danish resolves", TranslationServer.tr("MENU_PLAY_STORIES"), "Spil en historie")
	checks.check("an unknown key falls back to the key itself", TranslationServer.tr("NOT_A_REAL_KEY") == "NOT_A_REAL_KEY")

	TranslationServer.set_locale(String(Settings.get_value("locale", "en")))


## The permission sentences are data in `PermissionFlow.PERMISSIONS`, not `tr()` calls in a screen, so the
## scan above cannot see them. A missing row would put a raw key on the screen that stands in front of the
## OS prompt - the one sentence this flow exists to have there (ADR-0018, OI-03).
func _check_permission_rows() -> void:
	var keys: PackedStringArray = []
	for permission: String in PermissionFlow.PERMISSIONS:
		for key: String in [PermissionFlow.label_key(permission), PermissionFlow.rationale_key(permission)]:
			if not keys.has(key):
				keys.append(key)
	for state: int in [
		SensorProvider.Permission.UNDETERMINED,
		SensorProvider.Permission.GRANTED,
		SensorProvider.Permission.DENIED,
		SensorProvider.Permission.UNSUPPORTED,
	]:
		var status_key := PermissionFlow.status_key(state)
		if not keys.has(status_key):
			keys.append(status_key)

	var missing: PackedStringArray = []
	for locale: String in ["en", "da"]:
		TranslationServer.set_locale(locale)
		for key: String in keys:
			var row := TranslationServer.tr(key)
			if key.is_empty() or row == key or row.strip_edges().is_empty():
				missing.append("%s (%s)" % [key, locale])
	checks.check("every permission names itself and says what it is for, in both languages",
		missing.is_empty(), ", ".join(missing))

	TranslationServer.set_locale(String(Settings.get_value("locale", "en")))


## Scans the scripts for tr("KEY") and fails on any key without a row in l10n/ui.csv.
## Exported builds do not ship .gd sources, so the scan is skipped (and says so) there.
func _check_screen_keys() -> void:
	var keys := _keys_used_in_scripts()
	if keys.is_empty():
		print("note  [l10n] no .gd sources to scan (this is normal in an exported build)")
		return

	print("note  [l10n] scanning %d tr() keys used by screens and engine UI" % keys.size())
	for locale: String in ["en", "da"]:
		TranslationServer.set_locale(locale)
		var missing: PackedStringArray = []
		for key: String in keys:
			if TranslationServer.tr(key) == key:
				missing.append(key)
		checks.check("every UI key has a %s row in l10n/ui.csv" % locale, missing.is_empty(), ", ".join(missing))

	TranslationServer.set_locale(String(Settings.get_value("locale", "en")))


## A placeholder that is in one language's row and not the other is a crash waiting for a phone set to
## that language: `tr("KEY") % value` fails when the row has nowhere to put the value. This compares the
## placeholders each language asks for, in order, and also fails a row that exists but says nothing
## (OI-22). A two-placeholder string is where this goes wrong most easily - `NET_ROOM_RECREATED` names the
## dead code and the live one, in that order, in both languages.
func _check_placeholders_match() -> void:
	var keys := _keys_used_in_scripts()
	if keys.is_empty():
		print("note  [l10n] no .gd sources to scan, so placeholders were not compared")
		return

	var mismatched: PackedStringArray = []
	var empty_rows: PackedStringArray = []
	for key: String in keys:
		TranslationServer.set_locale("en")
		var english := TranslationServer.tr(key)
		TranslationServer.set_locale("da")
		var danish := TranslationServer.tr(key)
		if english == key or danish == key:
			# A missing row belongs to the check above; comparing placeholders for it would report the
			# same problem twice.
			continue
		if english.strip_edges().is_empty() or danish.strip_edges().is_empty():
			empty_rows.append(key)
		var english_marks := _placeholders(english)
		var danish_marks := _placeholders(danish)
		if english_marks != danish_marks:
			mismatched.append("%s: en %s vs da %s" % [key, str(english_marks), str(danish_marks)])

	checks.check("every UI key says something in both languages", empty_rows.is_empty(), ", ".join(empty_rows))
	checks.check("a formatted string asks for the same placeholders in both languages",
		mismatched.is_empty(), "; ".join(mismatched))

	TranslationServer.set_locale(String(Settings.get_value("locale", "en")))


## The format specifiers a row expects, in the order they appear.
func _placeholders(text: String) -> PackedStringArray:
	var found: PackedStringArray = []
	var pattern := RegEx.create_from_string("%[a-zA-Z]")
	for match_result: RegExMatch in pattern.search_all(text):
		found.append(match_result.get_string(0))
	return found


func _keys_used_in_scripts() -> PackedStringArray:
	var found: PackedStringArray = []
	var pattern := RegEx.create_from_string("tr\\(\"([A-Z0-9_]+)\"")
	_scan_dir("res://", pattern, found)
	return found


## This engine build has no recursive directory listing, so walk it by hand.
func _scan_dir(path: String, pattern: RegEx, found: PackedStringArray) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return

	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		if dir.current_is_dir():
			# .godot/ and the editor's caches are not source.
			if not entry.begins_with("."):
				_scan_dir(path + entry + "/", pattern, found)
		elif entry.ends_with(".gd"):
			var full_path := path + entry
			# This tool quotes example keys; scanning it would be circular.
			if not full_path.contains("tests/l10n_checks"):
				var text := FileAccess.get_file_as_string(full_path)
				for match_result: RegExMatch in pattern.search_all(text):
					var key := match_result.get_string(1)
					if not found.has(key):
						found.append(key)
		entry = dir.get_next()
	dir.list_dir_end()
