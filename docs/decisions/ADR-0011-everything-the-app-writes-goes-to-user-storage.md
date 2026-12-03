# ADR-0011: everything the app writes goes to `user://`, saves are per story

Status: accepted.

## Context

`res://` is read-only in an exported build. A story installed from a catalog, a half-finished run,
a settings change and a diagnostic log all have to survive an app update, an app restart and a phone
being swiped away mid-puzzle.

## Decision

| Path | Contents |
| --- | --- |
| `user://settings.cfg` | Settings screen values (`main/settings.gd`, `Settings.DEFAULTS`) |
| `user://saves/<story_id>.json` | one save per story: `schema_version`, `story_id`, `saved_at`, `state`, `progress` |
| `user://logs/latest.log` | the log ring buffer exported (`Log.save_to_file()`) |
| `user://stories/` + `index.json` | installed stories and their checksums (`LocalStoryStore`) |
| `user://tmp/` | download scratch (`remote_catalog.json`, a downloaded pack) |
| `user://photos/` | photo evidence for `photo_task`-style steps |
| `user://dev_config.json`, `user://dev_sensors.json` | dev overrides and a simulated starting position |
| `user://net_probe_code.txt` | hand-off between the host and guest probes in `tools/net_smoke.sh` |
| `user://net_probe_step.txt` | the step a probe had reached, so another probe can prove it resumed onto the same one (OI-32) |

Saves are per story (`SaveStore.save_path(story_id)`), so two stories can be in progress at once and
"Resume" is per story. `Session.save_progress()` writes after each solved step and each narrative
advance, and **clears** the save when a story is finished - a finished story is not resumable.
`main/lifecycle.gd` writes again on pause, focus-out, pre-delete and quit.

Group play does not depend on these files: the relay holds the shared cursor (ADR-0002), and a phone
that dies rejoins from `game_started` or the latest `step_advanced`.

## What it buys

- A run survives everything the OS does to the app, and deleting one file restarts one story.
- Nothing user-generated is in `res://`, so an app update never overwrites a player's progress.
- The save carries `schema_version`, which is what a future migration will key on.

## What it costs

- Two app windows on one machine share one `user://`, so a manual group test shares saves and
  settings (documented in `docs/ops/testing.md`: expect *Resume* to reflect whichever window saved
  last).
- The headless check suites write into the same development profile, so `user://saves/` fills with
  `harbour_windows` runs and `user://settings.cfg` gets values from `main/settings.gd` tests.
- Saves are per story but settings are one shared file: no per-player profile on a shared phone.

## When to revisit

When the save format changes, add a `migrate()` to `SaveStore` keyed on `schema_version` rather than
refusing to load an old file (OI-17). When several players share one phone, move to
`user://profiles/<player>/saves/...` and keep the story saves where they are.

## Amendment (OI-32, 2026-03-12)

"group play does not depend on these files" is now narrower. It still holds for play: a member follows the
room's cursor, never its own file, and a phone that rejoins a live room is put on the group's step by the
`room_state` the relay hands it (ADR-0016). What changed is recovery: the phone that re-hosts a room after the
relay lost it seeds the new room from the save it wrote for that story
(`Session._resume_recreated_room()`), because that file is the only copy of the group's step that survives a
relay with no room state on disk (ADR-0017).

So one save now serves two players: the same `user://saves/<story_id>.json` is what a solo player resumes from
the menu *and* what a group's host resumes a room from, since `Session.save_progress()` writes during group
play too. That was already true of the writing; only the reading is new. It costs:

- a group's continuity sits on one phone's file, and that phone has to be the one that re-hosts the room;
- a save this build cannot read is a refusal there too, so the host says it cannot resume rather than announcing
  a step it cannot back (OI-17's rule);
- pressing Start after that refusal is the player's own decision to start the story again, and it does write a
  fresh save - the app does not do it behind them.

`StoryRuntime.restore_state()` is the other half: `ok` answers "does this state fit this story", not "is this
step's gate satisfied here", because standing at a clue the group has not opened is where the player was, and
refusing that would throw the save away.
