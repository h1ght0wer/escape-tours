# ADR-0013: a Godot API is used only after this engine build has been shown to have it

Status: accepted.

## Context

Two shipping bugs in one week were pure API guesses about GDScript:

- `ui/screens/create_game.gd` used a global `left(raw, 24)`. GDScript 4 has `String.left()` as a
  method and no global `left()`, so the whole screen script failed to *parse* and the Create button
  could not open a screen at all.
- `engine/puzzles/count_entry/count_entry.gd` used
  `ClassDB.class_get_class_constant("VirtualKeyboard", "TYPE_NUMBER")`. In Godot 4.6 that ClassDB
  method does not exist, `VirtualKeyboard` is not a class with such a constant, and the useful
  constant is `LineEdit.KEYBOARD_TYPE_NUMBER` via `ClassDB.class_get_integer_constant()` - verified
  by dumping this engine's extension API.

Neither was caught by the checks that existed at the time: `--auto-play` only loads the play screen,
and the engine and relay checks never touch UI.

## Decision

An engine API enters this codebase only if it is **proven by a check that runs** or **guarded so a
missing constant degrades instead of breaking a puzzle**. The concrete rules:

- Prefer `String.substr(0, n)` over `left()` / `right()`, and name the limit
  (`MAX_NAME_LENGTH`, `MAX_DIGITS`, `PLAYER_NAME_MAX_LENGTH`) rather than repeating a literal.
- Look engine constants up through `ClassDB.class_has_integer_constant()` before
  `ClassDB.class_get_integer_constant()`, behind a helper, and keep the feature optional
  (`_request_numeric_keyboard()` asks for a numeric keyboard if the engine can, and the puzzle still
  plays if it cannot).
- Never hand a `Node` to a deferred callback. Bind `get_instance_id()` and look the node up again
  (`Router._finish_screen(screen_id)`), because a tween callback can arrive after the node is gone.
- Kill tweens before freeing the nodes they animate (`Router.finish_fading()`).
- Never treat a successful `ResourceLoader.load()` as proof a script compiled: a script with parse
  errors still loads as a `GDScript` resource. The tell is `script.can_instantiate()`, which is what
  `tests/ui_checks.gd` checks for every `.gd` in the project.
- Dump the API when unsure: `godot --headless --path . --dump-extension-api` and grep
  `extension_api.json` - or write a throwaway probe scene, and delete it before committing, because
  the compile sweep compiles everything in `res://`.

## What it buys

- A broken screen script fails `tools/run_checks.sh` in seconds instead of at a player's tap, and
  the failure names the file and line.
- Engine-version assumptions become visible instead of implicit, which matters while the pinned
  feature set is `4.6` and a distribution package may patch it.

## What it costs

- Defensive code where the engine could simply have been trusted, and a compile sweep that compiles
  every file in the project - including throwaway files you forgot to delete.

## When to revisit

When the project moves to a pinned Godot version with a locked `extension_api.json` in version
control, the constant lookups can be simplified - but keep `can_instantiate()`, the tween discipline
and the compile sweep: those are about our own mistakes, not the engine's.
