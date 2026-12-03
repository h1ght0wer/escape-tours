# ADR-0016: a lost connection is retried, and the room is asked for by code

Status: accepted. Closes OI-07; stands on ADR-0015, which is what makes a room worth coming back to.

## Context

`net/client/net_client.gd` used to emit `closed` on any transport loss, and `App._on_connection_state()`
sent the player to the problem screen. Walking out of wifi range, a relay restarted behind a hostname, or a
suspend dropping a WebSocket all ended the group session permanently - while the relay went on running a
room that no longer had anyone missing (ADR-0015 lets a room run without its host at all, and `Room` closes
only when its last member goes). The app was quitting games the relay was still hosting.

Retrying without a limit is not the answer either. A phone in a dead zone should stop and say so, and eight
phones hammering one relay that is down is a stampede rather than a recovery.

## Decision

**"The player left" and "the connection died" are different facts.** `Net.keep_room_alive` is the one bit
that says which: `Net.want_room(true)` when `SessionClient` asks for a room, cleared by `leave_room()` or
`disconnect_from_server()`. Only the second is dialled again.

**The schedule is its own object.** `ReconnectPolicy` (`net/client/reconnect_policy.gd`) answers
`decide(keep_room_alive, reason)` with retry / wait / attempt / total / the sentence to show. Six retries at
1, 2, 4, 8, 16 and 16 s - 47 s in total - measured against the relay's own clock (`RoomManager.ROOM_IDLE_TIMEOUT_S`,
120 s) rather than picked as a round number. `Net` owns a policy, resets it when a dial succeeds or when the
player asks for a room afresh, and treats a dial that never completes as a loss after
`CONNECT_TIMEOUT_SECONDS` (8 s) instead of waiting politely.

**While it is retrying, nothing is reported as lost.** `Net` emits `reconnect_scheduled` instead of `closed`;
`SessionClient` and `Session` forward it as `reconnecting`; the play screen's HUD and the lobby status line
say "reconnecting, attempt 2 of 6". The signal that ends a game - `connection_state(false, ...)` - only
arrives when the policy is spent, and it carries the reason plus what the policy did about it.

**A room is asked for, never assumed.** `SessionClient` keeps `wanted_room()` - the code, the name it joined
as, the story, and whether this phone was the host - and after a dial that succeeded on a retry it sends
`join_room` with that code. It never sends `create_room`: starting a room is the one thing only its first
phone may do, or a group whose relay restarted would split into two rooms playing the same story. What comes
back is `room_renewed`, with a kind:

- **rejoined** - the room was still there: same code, same members, this phone is put back on the step the
  group is on (`Session._sync_member_with_room`). Applying the cursor is limited to that moment on purpose:
  applying it to every broadcast would drag a member back behind the fact it has just published (ADR-0015).
- **recreating / recreated** - this phone started the room and the relay no longer had it, so it started it
  again. The code changed, which the lobby says out loud because a group shares codes by reading them to
  each other.
- **gone** - this phone was a member, and only whoever started the room may start it again.

**A give-up ends in an offer, not a dead end.** When the policy is spent, `Session.room_loss(kind)` names
what this phone may still do: `ROOM_LOSS_RETRY` for one that may ask its own room again - `Session.retry_room()`
spends a whole fresh budget on the remembered code - and `ROOM_LOSS_NEW_CODE` for a member that may not start
it, which `ProblemScreen` offers as *Join a room with a code* (OI-31).

## What it costs

- A phone in a dead zone spends 47 s dialling before it admits defeat. That is the price of not quitting a
  game the relay is still hosting.
- A relay restart empties rooms - decided behaviour, not a gap (ADR-0017) - so the "recreated" path loses
  where the group had got to: the story starts again and the new code has to be passed around out loud. Each
  phone's own save still holds its progress, and group play never reads it (OI-32).
- A re-join is a fresh member row. The relay hands out a new peer id, so a returning phone is not the member
  it used to be and cannot simply take back a host role it lost - which ADR-0015's handover cooldown already
  assumes.
- Reconnecting is only as trustworthy as the room code (OI-08): what a returning phone proves is that it
  knows the code, not that it is the phone that left.
- `Net.drop_connection()` exists so a probe can imitate wifi going out. A test harness cannot walk a phone
  out of range, and this is the one place the transport is poked directly.

## When to revisit

When OI-08 issues per-room tokens, a re-join should present the token it was given instead of a code and a
name, and a relay should be able to tell a returning member from a stranger who read the code. ADR-0017
decided rooms are ephemeral, so "recreated" is what a relay restart is called today; if a hosted relay (OI-10)
ever makes a room worth keeping past its members, it should become "restored", and OI-32 is the cheaper route
to the same end - a group resuming on the host phone's own save. If a member's local progress ever becomes
independent of the host's cursor - the trigger ADR-0015 names - the re-join needs a real merge rather than a
snapshot.

## Amendment (OI-32, 2026-03-12)

The second cost above no longer reads as written. `recreated` still empties the room and still needs its new
code passed around out loud - that part is unchanged - but it no longer loses where the group had got to: the
phone that re-hosts seeds the new room from its own progress and announces that cursor before it shows its
story again (ADR-0017's amendment), and a member that joins a room that has already started is put on that
step by the `room_state` the relay hands it. Group play does read a save now, in exactly one place: the host's
recovery. Everything else in this decision - the schedule, the room asked for by code, only the phone that
started a room may start it again - is untouched.
