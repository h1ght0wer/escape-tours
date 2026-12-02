# ADR-0008: a step the device cannot measure must have an authored fallback

Status: accepted.

## Context

A gate depends on something the phone may not be able to answer: no location permission, no GPS
indoors, no camera, a target that has moved. If a gate that cannot be measured simply stays closed,
the story ends there and a group standing in the street has no way past - the worst failure this
game can have.

## Decision

Two different situations, deliberately handled differently (`engine/story/story_runtime.gd`):

- **Measurable but not satisfied** - the group is not there yet. The gate stays closed, the play
  screen shows the distance and offers *Check where we are* (`Session.retry_gate()`).
- **Not measurable at all** - the provider answered `{ok: false, reason}`. If the step authored a
  fallback, the runtime takes it: `fallback_applied[step_id] = true`,
  `fallback_applied_for` is emitted, and the play screen offers *We are here*
  (`Session.confirm_presence()` -> `StoryRuntime.confirm_fallback()`), which relays
  `fallback_confirmed` so the whole group moves together.

Only one fallback mode exists: `{"mode": "manual_confirm"}`, and `StoryValidator` rejects any other
(`fallback mode 'x' is not supported`). A gate built on a rule the device may not be able to answer -
`inside_radius`, `steps_at_least` or `capability`, listed in `StoryConditions.SENSOR_RULES` - must
declare a fallback: `StoryValidator` refuses the whole story without one, in CI and on the phone,
because a wall nobody can walk past is the worst thing a story can ship (ADR-0014). A gate built on
`flags`, `items`, `time_of_day` or `always` needs no fallback: a phone can always answer those, and an
author who wants no way past an *answerable* gate still gets no way past. `docs/ops/testing.md` tests
both: the closed gate with no teleport, and *We are here* on a step that has a fallback.

`fallback_applied` is part of the runtime state, so it survives a save, a relay snapshot and a late
joiner - a group does not get asked twice.

## What it buys

- No dead ends: a phone with no permissions can still finish a story whose author said that is
  acceptable. `content/stories/harbour_windows/manifest.json` states exactly that.
- The escape hatch is authored content, not a hidden engine cheat - the author decides which steps
  may be confirmed by a human.
- The group stays in step, because the confirmation is relayed like any other step event.

## What it costs

- `manual_confirm` trusts the group ("press the button when you are standing there"), which is a
  soft answer for a game whose answers are printed on a facade anyway - but it is not a measurement,
  and a story that uses it everywhere stops being a walking game.
- A step whose gate can only be answered by a sensor and whose fallback text is vague invites a group
  to press *We are here* without being there. The escape hatch is trust, and a story that uses it
  everywhere stops being a walking game.

## When to revisit

If a fallback should be a different puzzle rather than a button press, extend the fallback modes in
`StoryValidator` and `StoryRuntime` together - keep it data-driven, keep one supported mode at a
time, and give each new mode a case in `tests/engine_checks.gd`.
