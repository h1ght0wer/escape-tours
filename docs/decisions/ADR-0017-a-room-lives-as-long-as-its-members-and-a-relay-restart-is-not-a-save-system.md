# ADR-0017: a room lives as long as its members, and a relay restart is not a save system

Status: accepted. Decides OI-09. Stands on ADR-0016, which is what made the question sharp, and on
ADR-0015, which is what makes a room worth coming back to.

## Context

`RoomManager` keeps rooms in a `Dictionary` of `Room` nodes, and a `Room` holds a `RoomSnapshot`: the member
list and the latest cursor (`progress`, `story_state`, `started`). Nothing is ever written to disk. A room
closes the moment its last member goes (`RoomManager.on_peer_disconnected` reaps it as "last member left")
and otherwise after `ROOM_IDLE_TIMEOUT_S` (120 s) of silence.

ADR-0016 made a lost *connection* survivable, and `tools/net_smoke.sh` scenario 3 showed what is still lost:
kill the relay under a playing group and the survivor dials back, asks for the code it remembers, is refused,
and hosts the same story again - **at the first step, under a new code**. That is the `recreated` outcome,
and it is the only outcome a relay restart has today.

The obvious fix is to persist room state, and the code is almost ready for it: `RoomSnapshot.payload()`
already serialises the whole room and `from_payload()` already reads one back. What stopped this from being
done is that a room is not one thing. Its **cursor** survives a restart fine; its **member list** does not,
because peer ids are handed out per connection, so every persisted row would describe a member that no longer
exists. And a relay that writes files is a different relay than the one ADR-0001 describes: the relay may use
`net/shared/` plus the log, and nothing else.

Three positions were considered.

- **A. Ephemerality as the stated rule.** A room is a live roster plus the latest cursor and it dies with its
  members. Recovery across an accident is the room *code*, not the room.
- **B. Persist the cursor, restore rooms as shells.** Write code, story id, `started`, `progress`,
  `story_state` and `last_activity` - deliberately not members - reload them at boot as empty rooms, and let
  a re-join by the remembered code land on the group's step. `recreated` becomes `restored`.
- **C. Keep the relay dumb and let the host's phone carry the group back.** The host recreates its room and
  seeds it from its own `user://saves/<story_id>.json`, so the group resumes near where it stopped.

## Decision

**A room is not a durable object.** The relay keeps no room state on disk and gains no file path. A room
exists while at least one member is in it, and `RoomSnapshot` is a live roster plus the latest cursor - not a
save. Continuity across an accident lives in the **room code** (ADR-0016): a phone that comes back asks for
that code, and whatever the relay still has behind it is what the group returns to.

**"Restart the room, not the game" is the documented recovery**, and `recreated` is its name on screen: the
phone that started the room starts it again with the same story under a new code, says that code out loud, and
the rest of the group joins it. A member cannot do this for itself - ADR-0016 gives a room one starter just as
ADR-0015 gives it one cursor writer - which is why its outcome is `gone`.

**B is deferred, not rejected on principle.** It buys a file format, a `schema_version` to migrate, a rule for
what counts as a stale restored room, a rule that restored codes must be fed into `RoomCode.generate()` so a
new group cannot take a live one, and a store path `tests/relay_checks.gd` can point elsewhere - that suite
runs `RoomManager` in process, and keeping suites out of a developer's `user://` is what OI-19 was closed for.
It also gives the relay a capability ADR-0001 currently forbids. All of that is worth paying for when a relay
outlives the group's session. Today a relay restart is something a developer does with Ctrl+C, not something a
player does: the accident that actually happens is a phone losing wifi, and ADR-0016 already handles that
without losing the room. It belongs behind OI-10 - a relay that is hosted rather than started by hand.

**C is the cheaper thing a player would feel, and it is not done here.** It reuses code that exists
(`SaveStore`, `StoryRuntime.restore_state`) and the authority rule that exists - the host's cursor is the
room's truth, so a seeded cursor cannot fight anyone. It is tracked as OI-32 rather than assumed, because it
is the first time group play would *read* a save, which ADR-0011 currently says it never does, and because it
puts the group's continuity on one phone.

## What it costs

- A relay restart costs a group its step: `recreated` restarts the story from the beginning.
- Every phone already writes `user://saves/<story_id>.json` during group play (`Session.save_progress()` runs
  after each solved step and each advance) and group play never reads one back: `Session.start_group_play()`
  builds a fresh `StoryRuntime`, and only `resume_saved()` - solo - loads a save. That asymmetry is the shape
  of OI-32.
- A member whose room died has no recovery of its own. It is told to ask for a new code and is taken to the
  join screen where that code can be typed in (OI-31, closed as an offer rather than as a recovery): the
  room itself is not there any more for it to return to.
- Nothing in this decision makes a relay restart *rarer*. It makes it legible.

## When to revisit

When a hosted relay exists (OI-10) - or a TLS-and-token relay (OI-08) makes a room worth keeping after its
members have gone - B becomes a real choice, and ADR-0016's `recreated` should become `restored`. If OI-32
lands first, the group's step survives on the host's phone instead, and this decision should be re-read
against that: a room that resumes from a phone's save has a durable part after all.

## Amendment (OI-32, 2026-03-12)

**C was done, so the first cost above no longer holds.** `Session._resume_recreated_room()` runs on the
`recreated` outcome: the phone that started the room seeds the new room from its own progress - the runtime it
is still standing on, or the save it wrote for that story - and hands that cursor to `client.announce_started()`
before it shows its story again. `recreated` is still "restart the room, not the game": a new code, the same
story, the group told both. What is no longer lost is the step.

The rule that made this fit the decision is ADR-0015's, unchanged: a seeded cursor is announced by the room's
one cursor writer, so it cannot fight anyone, and a member that walks into the re-hosted room is put on that
step by the `room_state` the relay hands it (`Session._sync_member_with_room()`, which now also runs for a fresh
join into a room that has already started). ADR-0017's own terms hold: the relay still writes nothing, the room
is still a live roster plus the latest cursor, and recovery across the accident is still the room code.

**Re-read this ADR against that**, as its "When to revisit" asked. A room that resumes from a phone's save does
have a durable part, and it is on the phone rather than on the relay. B (persist the cursor) is still deferred
behind OI-10, but the argument for it is weaker where a group's host is already carrying the cursor, and the
argument against it - that a restored room is a room nobody is in - is unchanged.
