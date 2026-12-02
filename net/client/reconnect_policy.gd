class_name ReconnectPolicy extends RefCounted
## When a lost relay should be dialled again, and when to stop (OI-07).
##
## Three different accidents look identical from here: a phone walks out of wifi range, a relay is
## restarted behind it, a suspend drops a WebSocket. In the first and third the room is usually still
## alive - `RoomManager` keeps a room while anyone is left in it, and ADR-0015 lets it run on without its
## host - so a client that gives up on the first failure is quitting a game that is still running.
##
## The waits grow because a relay that is down stays down, and eight phones retrying every second is a
## stampede rather than a recovery. The attempts are bounded because a phone in a dead zone should stop
## burning battery and say so, and because a room nobody is in is not coming back.
##
## The budget is set against the relay's own clocks: `Room.leave` closes a room the moment its last member
## goes, and `RoomManager` reaps one after `ROOM_IDLE_TIMEOUT_S` (120 s) of silence, so 47 s of waiting
## covers every room still worth dialling into - a room with anyone left in it is alive for the whole
## schedule, and a room nobody is in is already gone. A peer whose socket stays open but stops answering is
## reaped after `MEMBER_TIMEOUT_S` (30 s), and a phone that reconnects on a new socket is a fresh member row
## either way: the same room, the same code and the same step, but not the member it used to be (ADR-0016).

const RETRY_WAITS_SECONDS: Array[float] = [1.0, 2.0, 4.0, 8.0, 16.0, 16.0]

var retries_used: int = 0
var seconds_waited: float = 0.0


## The whole decision a lost connection leads to: dial again, or stop and say why. `keep_room_alive` is
## the fact that separates a player who left from a relay that died (OI-07).
##
## Returns {"retry": bool, "wait": float, "attempt": int, "total": int, "reason": String, "text": String}.
## `text` is what the app shows when it stops: the reason it was given, with the attempts spent when
## the policy is what ended the game.
func decide(keep_room_alive: bool, reason: String) -> Dictionary:
	if not keep_room_alive:
		return {"retry": false, "wait": -1.0, "attempt": retries_used, "total": total_retries(), "reason": reason, "text": reason}

	var wait := next_delay()
	if wait < 0.0:
		var text := "%s (%s)" % [reason, give_up_text()]
		reset()
		return {"retry": false, "wait": -1.0, "attempt": 0, "total": total_retries(), "reason": reason, "text": text}

	return {
		"retry": true,
		"wait": wait,
		"attempt": retries_used,
		"total": total_retries(),
		"reason": reason,
		"text": "%s; %s" % [reason, describe()],
	}


## The seconds to wait before the next dial, or -1.0 when this policy is spent. Each call counts one
## retry, so a caller that asks twice without dialling has simply counted two attempts.
func next_delay() -> float:
	if retries_used >= RETRY_WAITS_SECONDS.size():
		return -1.0
	var wait: float = RETRY_WAITS_SECONDS[retries_used]
	retries_used += 1
	seconds_waited += wait
	return wait


func total_retries() -> int:
	return RETRY_WAITS_SECONDS.size()


func spent_seconds() -> float:
	return seconds_waited


func reset() -> void:
	retries_used = 0
	seconds_waited = 0.0


## Why the client stopped, in the sentence the problem screen shows. A player who was watching a
## reconnect counter deserves to be told it ran out rather than being shown "connection lost" again.
func give_up_text() -> String:
	return "stopped trying after %d attempts over %.0f s" % [retries_used, seconds_waited]


func describe() -> String:
	return "retry %d of %d, %.0f s waited" % [retries_used, total_retries(), seconds_waited]