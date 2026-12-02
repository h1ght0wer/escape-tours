class_name Checksum
extends RefCounted
## SHA-256 of a story pack, used by story_store before content is trusted.
##
## Two policies on purpose (ADR-0014):
##   - content that shipped inside the app (`res://`) - a missing checksum is a warning, because
##     the file came out of the same signed build the app is running from.
##   - content fetched over HTTP - a published checksum is required. verify_download() refuses
##     when it is absent, malformed or wrong, so a mirrored, truncated or swapped pack cannot
##     install and half-play.

const DIGEST_HEX_LENGTH := 64
const DIGEST_PATTERN := "^[0-9a-f]{64}$"

static var _digest_regex: RegEx = RegEx.create_from_string(DIGEST_PATTERN)


static func file_sha256(path: String) -> String:
	if not FileAccess.file_exists(path):
		return ""
	var context := HashingContext.new()
	if context.start(HashingContext.HASH_SHA256) != OK:
		push_warning("Could not start hashing for %s" % path)
		return ""
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		push_warning("Could not open %s for hashing" % path)
		return ""

	while not file.eof_reached():
		var chunk := file.get_buffer(4096)
		if chunk.is_empty():
			break
		context.update(chunk)
	file.close()
	return context.finish().hex_encode()


## True when the value is what a catalog is allowed to publish: a lowercase hex sha256.
static func is_valid_digest(value: String) -> bool:
	var text := value.strip_edges().to_lower()
	if text.length() != DIGEST_HEX_LENGTH:
		return false
	return _digest_regex != null and _digest_regex.search(text) != null


## Strict verification for anything that arrived over HTTP. {"ok": bool, "reason": String}.
## An absent checksum is a refusal here, not a warning: that is the whole gate that makes a
## downloadable story trustworthy (ADR-0014).
static func verify_download(path: String, expected: String) -> Dictionary:
	if expected.strip_edges().is_empty():
		return {"ok": false, "reason": "no checksum published for %s; a downloaded story must publish one" % path}
	if not is_valid_digest(expected):
		return {
			"ok": false,
			"reason": "published checksum for %s is not %d hex characters" % [path, DIGEST_HEX_LENGTH],
		}
	var actual := file_sha256(path)
	if actual.is_empty():
		return {"ok": false, "reason": "could not read %s to verify it" % path}
	if actual != expected.to_lower():
		return {
			"ok": false,
			"reason": "checksum mismatch for %s (got %s, expected %s)" % [path, actual, expected.to_lower()],
		}
	return {"ok": true, "reason": ""}


## Lenient verification, for content that shipped inside the app. An empty expected value means
## "not published yet" and is accepted with a warning rather than treated as a mismatch.
## Never call this for a downloaded pack - use verify_download().
static func matches(path: String, expected: String) -> bool:
	if expected.is_empty():
		push_warning("No checksum published for %s; skipping verification" % path)
		return true
	var actual := file_sha256(path)
	if actual.is_empty():
		return false
	return actual.to_lower() == expected.to_lower()