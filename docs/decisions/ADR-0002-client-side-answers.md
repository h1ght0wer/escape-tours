# ADR-0002: answers are checked on the phone

Status: accepted.

## Context

A group stands in one street with several phones. One phone hosts, the relay carries room
state. Where should a clue's expected answer live, and who decides whether the group got it
right?

Server-side checking is the "secure" answer, but it means the relay must know every story's
answers, store them, and be the thing that has to be hardened - for a casual, cooperative,
pay-once walking game where the answer is printed on a facade for anyone to read.

## Decision

Answers live in the story JSON next to the clue (`"verify": { "method": "count", "expected": 9 }`)
and are checked on the device by `engine/story/answer_checker.gd`. The relay never sees an
answer:

- `NetMsg.RELAY_PAYLOAD_KEYS` limits each message type to its documented keys.
- `NetMsg.SENSITIVE_KEYS` (`answer`, `solution`, `expected`, `verify`, `passcode`, ...) is
  stripped at any depth by `NetMsg.sanitize()`, which `RoomManager` applies before relaying.
- The relay stores only the member list, the story id, the latest `progress` and the latest
  `story_state` (the runtime cursor: step id, flags, items, solved steps) - enough for a late
  joiner or a crashed phone to land on the right step.

`tests/relay_checks.gd` asserts this: an answer smuggled into a step event or nested inside
`story_state` does not reach the rest of the room.

## What it costs

- Anyone who unpacks the exported `.pck` can read the answers. Accepted: they can also read
  them off the building.
- A dishonest client can lie about progress and hand the room a fake `story_state`. The relay
  refuses unknown message types, wrong story ids and floods, and only relays documented keys -
  it does not try to decide truth. For a cooperative game with people who know each other,
  that is the right amount of trust.

## When to revisit

If stories become downloadable content that is paid for separately, or if competitive/leaderboard
play appears: fetch a solutions file alongside the story in `story_store/` and move the check
server-side. The change is confined to `answer_checker.gd` and `story_store/`; story JSON and
the screens keep their shape.