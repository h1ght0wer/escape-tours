class_name RoomCode
extends RefCounted
## Short, spoken-aloud join codes.
##
## An escape room group is standing together and one phone hosts: the code has to be
## readable on a lobby screen and repeatable over noise, so it uses six characters from an
## alphabet with the easily-confused characters removed (no I, O, 0, 1) and is displayed
## as ABC-123.

const ALPHABET := "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
const LENGTH := 6
const MAX_GENERATE_ATTEMPTS := 20


static func generate(avoid: Dictionary = {}) -> String:
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	for attempt in MAX_GENERATE_ATTEMPTS:
		var code := _generate_once(rng)
		if not avoid.has(code):
			return code
	# 32^6 codes against at most MAX_ROOMS (40) live rooms makes 20 misses in a row
	# astronomically unlikely; the old fallback appended a digit here, which produced a
	# 7-character string that normalize() rejects by length - an unusable code by
	# construction (code review, June 2026). Draw a fresh full code instead: it is
	# always well-formed, and a collision after 20 misses means the avoid set is already
	# pathological.
	return _generate_once(rng)


static func normalize(text: String) -> String:
	var cleaned := text.to_upper().replace(" ", "").replace("-", "").replace("\t", "")
	for character in cleaned:
		if not ALPHABET.contains(character):
			return ""
	return cleaned if cleaned.length() == LENGTH else ""


## Per-character filter for the field a player types into: keeps the characters that are in
## the alphabet, drops the rest, uppercases what survives. `normalize()` stays the strict,
## all-or-nothing gate used when joining. The join field used to run normalize() on every
## keystroke and assign the result back, so one stray character wiped the whole code (code
## review, June 2026); filter_typed() drops the stray character and keeps the rest.
static func filter_typed(text: String) -> String:
	var out := ""
	for i in text.length():
		var character := text[i].to_upper()
		# to_upper() can map one character to several (e.g. ß -> SS); only single
		# characters can be alphabet members.
		if character.length() == 1 and ALPHABET.contains(character):
			out += character
	return out


static func is_valid(text: String) -> bool:
	return not normalize(text).is_empty()


static func for_display(code: String) -> String:
	if code.length() != LENGTH:
		return code
	return "%s-%s" % [code.substr(0, 3), code.substr(3, 3)]


static func _generate_once(rng: RandomNumberGenerator) -> String:
	var code := ""
	for i in LENGTH:
		code += ALPHABET[rng.randi_range(0, ALPHABET.length() - 1)]
	return code