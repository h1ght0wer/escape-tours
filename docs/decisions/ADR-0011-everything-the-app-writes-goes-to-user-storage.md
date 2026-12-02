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
