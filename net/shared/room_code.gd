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
	# Extremely unlikely with 30^6 codes, but never return a colliding code silently.
	return _generate_once(rng) + str(rng.randi_range(2, 9))


static func normalize(text: String) -> String:
	var cleaned := text.to_upper().replace(" ", "").replace("-", "").replace("\t", "")
	for character in cleaned:
		if not ALPHABET.contains(character):
			return ""
	return cleaned if cleaned.length() == LENGTH else ""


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