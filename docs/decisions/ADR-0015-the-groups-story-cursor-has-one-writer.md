# ADR-0015: the group's story cursor has one writer

Status: accepted. Supersedes ADR-0012 (which named this revisit in its *When to revisit*).

## Context

Four phones stand in one street and any of them can solve a clue. ADR-0012 let every phone publish
the whole story cursor - `step_solved` and `step_advanced` both carrying `{progress, story_state}` -
and the relay kept whichever arrived last. That is simple, and it has a bug a living room will find:
`Session._on_story_event` applies an arriving cursor with `StoryRuntime.restore_state()`, so a slow
or stale member can drag the whole group back a step, and two phones solving at the same moment
overwrite each other's flags.

A revision number is the obvious fix and the wrong one here. Two phones that both publish `N+1` from
their own `N` need a tie-break, and the loser then believes something the room does not - which needs
a reject-then-resync state machine to repair. That machinery earns its cost only when two members may
legitimately diverge, which ADR-0012 already listed as the trigger: two groups, a leaderboard, a
scoring story. None of that exists.

What does exist is narrower than it looks. `StoryRuntime` mutates shared state in exactly one place:
`_complete_step()` → `_apply_reward()` + `_apply_actions()` (`engine/story/story_runtime.gd`). There is
no player-chosen mutation - no picking an item up, no setting a flag by hand - and completing a step
has the same effect on every phone because the effect comes from story data, not from the player. The
group therefore has exactly one fact to agree on: **which steps are complete**. One writer is enough
to hold that fact.

## Decision

Relay traffic splits into two kinds, declared in `NetMsg.CURSOR_TYPES` and `NetMsg.FACT_TYPES`.

- **Cursor events** - `game_started`, `step_advanced`, the only types that carry `progress` and
  `story_state` - are published **by the host only**. `RoomManager._handle_room_event` refuses them
  from anyone else, and `mark_started` is host-only too.
- **Fact events** - `step_solved`, `step_failed`, `hint_used`, `fallback_confirmed`, and the new
  `advance_requested` and `story_unavailable` - may come from any member and **never carry a cursor**.
  `step_solved` lost `progress` and `story_state` from `NetMsg.RELAY_PAYLOAD_KEYS`: nothing consumed
  them, and they were a second channel for a stale cursor.

`Session` behaves according to who is speaking (`main/game_session.gd`):

| A player does | Host publishes | Member publishes |
| --- | --- | --- |
| answers a clue | `step_solved` + one `step_advanced` | `step_solved` |
| presses Continue on a narrative step | `step_advanced` | `advance_requested` |
| confirms presence for a fallback | `fallback_confirmed` + `step_advanced` | `fallback_confirmed` |
| asks for a hint, answers wrongly | `hint_used` / `step_failed` | same |
| starts the group | `game_started` | refused locally: *Only the host can start the story* (`COMMON_HOST_ONLY`) |

Every phone that hears a fact applies it to its own runtime through two narrow methods,
`StoryRuntime.complete_step_from_group(step_id)` and `confirm_gate_from_group(step_id)`: they no-op
unless the phone is standing on that step and it is not already done. The local, gate-checked
`advance()` stays the only way a phone may move itself, so a relay message cannot skip a puzzle.
Only the host republishes the cursor, which is what re-syncs late joiners and any drift.

The relay and the app announce what they speak with `NetMsg.GROUP_PROTOCOL` in the `create_room` and
`join_room` payloads, checked against `RoomManager.MIN_GROUP_PROTOCOL`. The envelope version
(`NetMsg.PROTOCOL_VERSION`) stays 1 - the framing did not change, and `NetMsg.decode()` drops a
mismatched `v` silently, which today means a hang rather than a message. An app too old to speak
group protocol 2 is refused at the door with a sentence it can show.

## What it buys

- One writer, so there is no conflict to resolve and no stale publisher that can rewind the group.
- A smaller trust surface than before. ADR-0012 let any member overwrite every phone's whole runtime
  with an arbitrary `story_state`. Now a member can only assert facts about the current step of the
  story the room is already playing, and the host role is assigned by the relay (`RoomSnapshot`),
  not claimed.
- Answers stay on the phones exactly as ADR-0002 said: **the host referees the cursor, not the
  answers**. It never learns whether an answer was right, only that someone completed a step.
- A member's own press still takes effect on its own phone immediately, and group facts land on every
  phone without waiting for the host. That matters because `_gate_satisfied()` reads the *local*
  `fallback_applied`: a phone that never applied the group's confirmation would stay gated at home.

## What it costs

- The host is a point of motion. A member that presses Continue waits for the host's `step_advanced`
  for that step type, so a host that stops publishing stops the room. Handover on disconnect already
  works (`Room._pick_host()`), and the relay now also notices a host that is connected but silent: a
  member's `advance_requested` is held (`Room.mark_request`), a cursor from the host clears it
  (`Room.note_cursor`), and if the request has waited `RoomManager.HOST_RESPONSE_SECONDS` (15 s) the room
  hands the role to the member that asked - the one member proved to want to play - and every phone gets a
  fresh snapshot saying who moves the group and why (`RoomSnapshot.host_change_reason`). A handover is not
  undone for `HANDOVER_COOLDOWN_SECONDS` (60 s). That is not the relay judging the story: it is the same
  decision the relay already made when a host disconnected, about who holds the room. The promoted member
  publishes its cursor at once (`Session._on_host_changed`) instead of waiting for the next press, and both
  screens say it: the lobby names the host a member is waiting on, and the play feed carries
  `GROUP_HOST_NOW` / `GROUP_HOST_NOW_YOU` / `GROUP_HOST_STALLED`. A phone whose connection dropped and came
  back is a *fresh* member row with a new peer id (ADR-0016), which is why the cooldown matters: coming back
  is not the same as never having left.
- `tries_by_step` and `history` in the shared cursor are the host's now. A resumed group sees the
  host's history, while `step_failed.tries` stays a per-member announcement.
- The host publishes more than it used to: every accepted fact costs it one `step_advanced`. Measured
  in `tests/relay_checks.gd::_check_burst()`: a full room - 8 members, so 7 of them solving the same
  clue in one window - is **7 member facts and 7 host cursors**, one cursor is **568 bytes** against
  the 16 KiB message limit, and `RelayGuard` allows **20 messages per 2 s per peer**, which leaves the
  host 13 messages of headroom for its own answers, hints and pings. Coalescing the host's publishes is
  therefore not worth its complexity yet; the measurement is in CI so the next person who multiplies
  host publishes sees it fail rather than find out on a walk.
- A member whose device cannot load the room's story is visible - `story_unavailable` reaches the room,
  ADR-0014 puts the reason on the problem screen, the refusal carries the kind a screen can act on, and
  the refusing member is marked in the room's own member list (`RoomSnapshot.note_refusal`) so the host
  can see which phones are stuck rather than reading one feed line.

## When to revisit

A stalled host is now noticed by the relay, but only through a member asking for something: a room where
everybody is quietly waiting on a hung host still waits, because there is no cursor or ping expected every
N seconds. If playtesting shows that case, the fix is a host heartbeat in `Room`, not a second writer.

Add a monotonic `revision` on top of this only when members may legitimately diverge - a leaderboard,
a scoring story, two groups racing the same story - and then only on the cursor events. Move
`advance_requested` from a request to a fact if playtesting shows members hammering Continue and the
host becoming the bottleneck. If the relay becomes a public service, the group-protocol handshake in
`RoomManager._handle_join` is where a per-room token belongs (OI-08). `story_unavailable` already marks
the refusing member in the member list and its problem screen offers the download (ADR-0014); if a
member should be able to *re-ask* after fixing its app or its catalog, the re-ask belongs there.