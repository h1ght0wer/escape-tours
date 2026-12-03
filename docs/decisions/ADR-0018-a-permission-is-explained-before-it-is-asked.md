# ADR-0018: a permission is explained before it is asked for, and a refusal is a playable state

Status: accepted. Decides OI-03. Stands on ADR-0007 (capabilities, not sensors) and ADR-0008 (a gate the
device cannot measure falls back to what the author wrote).

## Context

`platform/sensors/permissions.gd` has always known what each permission is for: every entry in
`PermissionFlow.PERMISSIONS` carried a `rationale_text_id`, and one of the three sentences was even written
into `l10n/ui.csv`. Nothing rendered any of it. `Sensors.request_permission(capability)` existed on every
provider, and no screen, no session path and no settings row ever called it. On a phone the result is the
usual one: the OS location prompt arrives in the middle of a story with no explanation in front of it, and
the player who says no gets a story whose clues measure a place they are not letting it measure - while the
app has no way back to that decision short of the phone's own settings.

Two things made this a decision rather than a missing widget.

- **Where the explanation goes.** A dialog inside the play screen keeps the story on screen but hides the
  explanation behind a game; a screen of its own is legible, but it interrupts a group that is already
  playing.
- **What a refusal means.** If a story's gates need location, is a denied permission a broken phone? ADR-0008
  already answered no for a device that cannot measure: a step that blocks on a sensor must author a
  `manual_confirm` fallback, and `harbour_windows` does exactly that ("GPS gates have manual_confirm
  fallbacks, so the story is playable on devices without location access"). A denial is a state the story is
  authored for, not a failure.

## Decision

**A permission is explained before this phone is asked for it, once per story per run.** `App` decides which
screen a started story gets (`_go_to_story()`): the play screen, unless the story's manifest needs a
permission whose state is `UNDETERMINED` - in which case the player gets `ui/screens/permissions.gd` first,
which renders each permission's name, its state and its rationale sentence, and offers the button that asks.
Nothing asks the phone on the way there: the check that closes this issue asserts the state is still
`UNDETERMINED` when the screen appears. The story is marked explained **as that screen appears**, not when the
player presses *Continue* - at most one explanation per story per run however the player leaves it, so a room
restart cannot drop a group that is already playing back onto a sensor screen. *Continue* only opens the story.

**A phone that has already refused is not nagged.** `DENIED` does not interrupt play; the story opens and its
gated clues land in the authored fallback path (ADR-0008). The way back to the permission is *Settings*,
which lists every permission this app declares - not only the ones the story in hand wants - with what this
phone said about each, and an *Ask again* button for the ones it has not answered yet or refused. A rationale
screen that came back at every story opening would be a second prompt the player cannot dismiss.

**The rationale is the app's own sentence, not the story's.** `rationale_text_id` became `rationale_key`, and
the values are `l10n/ui.csv` rows in both languages, because the request belongs to the app asking rather
than to the story being played. `tests/l10n_checks.gd` checks those rows by name: they are data, so the scan
that catches a screen asking for a key with no row cannot see them.

**The simulated phone can be put in the states a real phone sits in.** `Sensors.dev_set_permission(capability,
state)` moves the mock provider's answer between *not asked yet*, *allowed* and *refused*, and
`godot -- --unasked-permissions` puts every declared permission back to *not asked yet* at startup. Without
that, the flow this issue is about could only be reached on a device - and a flow that cannot be looked at
on the laptop it was written on is not finished, it is unverified.

## What it buys

- The prompt a player is most likely to deny is the one they were told something about first.
- Saying no is a playable state with a name on screen ("Not allowed", "a no does not end the story"), not a
  silent degradation into fallbacks nobody explained.
- A developer sees the whole flow before a phone is involved, and a check asserts the order rather than the
  widget.

## What it costs

- One more screen between a story and its first clue, once per story per run, on a phone that has not been
  asked yet. A group that is already playing is not interrupted - only a phone entering a story is.
- `App` now owns a per-story marker (`_permissions_explained`) and a seam for checks
  (`forget_permission_explanations()`), which is state in the navigation layer for a sensor concern. Marking
  on appearance has a cost worth naming: a player who walks away from the explanation without asking does not
  get told again this run, so on a phone the OS prompt can arrive with the sentence already read once.
- The simulated answer to being asked is always yes. That is enough to prove the ordering and the rows, and it
  is not enough to prove anything about a real OS: whether Android shows the prompt twice after a refusal,
  and what iOS does with `NSLocationWhenInUseUsageDescription` after one, are device behaviour (OI-02, OI-21).
- Only a manifest's `required_sensors` / `required_permissions` drive the screen. A story that turns out to
  need a capability mid-play - a `photo_task` step the author forgot to declare - reaches the OS prompt with
  no explanation in front of it, the same hole this decision closes for declared ones.

## When to revisit

When a real location plugin exists (OI-02) and this is walked on a phone (OI-21): what a real OS answers,
how often, and what a "don't ask again" refusal looks like in this screen's wording. If a story can acquire a
capability mid-play, the explanation has to move from a story-opening screen to the step that needs it - most
likely as a panel in the play screen, which is where the group already is.
