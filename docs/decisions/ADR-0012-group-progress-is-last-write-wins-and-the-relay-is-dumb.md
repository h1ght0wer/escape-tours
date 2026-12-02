# ADR-0012: group progress is last-write-wins, and the relay is deliberately dumb

Status: superseded by [ADR-0015](ADR-0015-the-groups-story-cursor-has-one-writer.md). Kept readable
because the limits named here are still the relay's limits - a dumb relay, client-side answers,
availability guards - and because *When to revisit* below is the change ADR-0015 made.

## Context

Four phones stand in one street and any of them can solve a clue. The relay exists to keep the room
together, not to referee it. Anything the relay must understand is code that has to run correctly on
a server nobody is babysitting, and answers are already client-side (ADR-0002).

## Decision

Every state-changing action publishes the whole cursor, not a delta. `main/game_session.gd` sends
`step_solved` followed by `step_advanced` with `{story_id, progress, story_state, by}`;
`advance_narrative()`, `confirm_presence()` and `use_hint()` publish their own event. The relay
stores only the latest sanitised snapshot and fans it out; a member applies it with
`StoryRuntime.restore_state()` (`Session._on_story_event`). A late joiner or a restarted phone lands
on the same step from `game_started` or the latest `step_advanced`.

There is no revision number, no ordering and no conflict resolution: **the last publish wins.**

The relay stores as little as it can get away with:
`NetMsg.RELAY_PAYLOAD_KEYS` limits each message type to its documented keys, and
`NetMsg.SENSITIVE_KEYS` (`answer`, `answers`, `solution`, `solutions`, `expected`, `verify`,
`passcode`) is stripped at any depth by `NetMsg.sanitize()` before anything is relayed.
`tests/relay_checks.gd` proves an answer smuggled into a step event or nested in `story_state` never
reaches the room.

Ids come from the relay, not from the client: a `WebSocketMultiplayerPeer` client always reports
unique id 1, so the relay assigns each member an id and echoes it back as `you` in `room_state`
(`net/client/net_client.gd` documents the quirk).

Availability limits live in one place, `net/server/guard.gd`: 20 messages per 2 s per peer, 16 KiB per
message (`NetMsg.MAX_MESSAGE_BYTES`), 40 rooms, 8 members per room, player names trimmed to 24
characters and made JSON-safe. `RoomManager` reaps a member silent for 30 s, closes a room idle for
120 s, and sweeps every 5 s. Handover: if the host drops, the next member becomes host.

## What it buys

- Any phone can drop, rejoin, or be the one that solved it, with no reconciliation code.
- The relay is small enough to audit, and nothing sensitive is ever stored.
- Whole-cursor snapshots make a late joiner correct by construction.

## What it costs

- Two phones solving the same clue at the same moment can clobber each other. For one cooperative
  group on one clue this is tolerated; for racing teams it is not.
- A dishonest client can hand the room a fabricated `story_state`. The relay refuses unknown types,
  wrong story ids and floods - it does not decide truth (accepted in ADR-0002).
- A relay restart loses every room; there is no persistence and no reconnect in the client
  (`Net` reports the loss, `App` shows the problem screen) - OI-07 and OI-09. Both since settled:
  ADR-0016 dials back into the room, and ADR-0017 decided that a relay restart really does lose a room.
- `ws://` today, not `wss://`: fine on a private LAN, not on the public internet (OI-08).

## When to revisit

Add a monotonic `revision` to step events and reject stale writes in `RoomManager` the moment group
play needs fairness (two groups, a leaderboard, or a scoring story). Move to TLS plus per-room
tokens plus persisted rooms when the relay becomes a public service - the protocol shape in
`net/shared/` is the contract to port (ADR-0001). Persisted rooms were considered and deferred exactly
there: behind a relay that outlives its group (ADR-0017, OI-10).
