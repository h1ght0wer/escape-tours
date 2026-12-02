class_name RoomSnapshot
extends RefCounted
## The relay's view of a room, sent to every member on join and after every change.
##
## It carries the story progress too, which is what makes a late joiner (or a phone that
## crashed and rejoined) land on the right step instead of restarting the story.

var code: String = ""
var story_id: String = ""
var host_peer_id: int = 0
var my_id: int = 0
var members: Dictionary = {}
var progress: Dictionary = {}
var story_state: Dictionary = {}
var started := false

## Why the host changed, when it changed at all: the room either lost its host or handed the role to a
## member that had been asking for the next step (ADR-0015). Carried so the app can say the reason
## instead of guessing from a member list that moved.
const CHANGE_LEFT := "left"
const CHANGE_STALLED := "stalled"
var host_change_reason: String = ""


func upsert_member(peer_id: int, name: String) -> void:
	members[peer_id] = {
		"name": name,
		"joined_at": Time.get_unix_time_from_system(),
		"last_seen": Time.get_unix_time_from_system(),
	}


func remove_member(peer_id: int) -> void:
	members.erase(peer_id)


func member_name(peer_id: int) -> String:
	return String((members.get(peer_id, {}) as Dictionary).get("name", "player"))


func member_count() -> int:
	return members.size()


func has_member(peer_id: int) -> bool:
	return members.has(peer_id)


func is_host(peer_id: int) -> bool:
	return host_peer_id == peer_id


func i_am_host() -> bool:
	return host_peer_id != 0 and host_peer_id == my_id


func names() -> PackedStringArray:
	var result: PackedStringArray = []
	for peer_id: int in members:
		result.append(member_name(peer_id))
	result.sort()
	return result


func touch(peer_id: int) -> void:
	if members.has(peer_id):
		(members[peer_id] as Dictionary)["last_seen"] = Time.get_unix_time_from_system()


## A member that says it cannot play the room's story is marked in the member list, so the host can see
## who is stuck instead of reading one feed line that scrolls away (ADR-0015, OI-30).
func note_refusal(peer_id: int, reason: String) -> void:
	if not members.has(peer_id):
		return
	(members[peer_id] as Dictionary)["refused"] = {
		"reason": reason,
		"at": Time.get_unix_time_from_system(),
	}


## Cleared by the member's next fact about the story: publishing one is proof it can play after all.
func clear_refusal(peer_id: int) -> void:
	if members.has(peer_id):
		(members[peer_id] as Dictionary).erase("refused")


func is_refused(peer_id: int) -> bool:
	return bool((members.get(peer_id, {}) as Dictionary).has("refused"))


func refusal_reason(peer_id: int) -> String:
	var refusal: Dictionary = (members.get(peer_id, {}) as Dictionary).get("refused", {}) as Dictionary
	return String(refusal.get("reason", ""))


func stale_peers(timeout_s: float) -> PackedInt32Array:
	var result: PackedInt32Array = []
	var now := Time.get_unix_time_from_system()
	for peer_id: int in members:
		if now - float((members[peer_id] as Dictionary)["last_seen"]) > timeout_s:
			result.append(peer_id)
	return result


func payload(for_peer_id: int = 0) -> Dictionary:
	# Peer ids are JSON keys, so they must be strings on the wire.
	var wire_members: Dictionary = {}
	for peer_id: int in members:
		wire_members[str(peer_id)] = members[peer_id]
	var result: Dictionary = {
		"code": code,
		"story_id": story_id,
		"host_peer_id": host_peer_id,
		"started": started,
		"members": wire_members,
		"progress": progress,
		"story_state": story_state,
		"host_change_reason": host_change_reason,
	}
	# A client cannot know its own id on the relay, so the relay tells it.
	if for_peer_id != 0:
		result["you"] = for_peer_id
	return result


static func from_payload(data: Dictionary) -> RoomSnapshot:
	var snapshot := RoomSnapshot.new()
	snapshot.code = String(data.get("code", ""))
	snapshot.story_id = String(data.get("story_id", ""))
	snapshot.host_peer_id = int(data.get("host_peer_id", 0))
	snapshot.my_id = int(data.get("you", 0))
	snapshot.started = bool(data.get("started", false))
	snapshot.progress = data.get("progress", {}) as Dictionary
	snapshot.story_state = data.get("story_state", {}) as Dictionary
	snapshot.host_change_reason = String(data.get("host_change_reason", ""))
	var wire_members: Variant = data.get("members", {})
	if wire_members is Dictionary:
		for peer_id_key: String in (wire_members as Dictionary):
			if not peer_id_key.is_valid_int():
				continue
			var entry: Variant = (wire_members as Dictionary)[peer_id_key]
			if entry is Dictionary:
				snapshot.members[int(peer_id_key)] = entry
	return snapshot


func describe() -> String:
	return "room %s story '%s' host %d members %d%s" % [
		RoomCode.for_display(code), story_id, host_peer_id, member_count(),
		" (started)" if started else " (lobby)",
	]