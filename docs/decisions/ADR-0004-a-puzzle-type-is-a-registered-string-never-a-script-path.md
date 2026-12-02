# ADR-0004: a puzzle type is a registered string, never a script path

Status: accepted.

## Context

A story step says `{"kind": "puzzle", "puzzle_type": "count_entry"}`. Something has to turn that
string into a widget the group can actually use - and it must be impossible for a downloaded story
to point at a script the app was never built with.

## Decision

`engine/story/registry.gd` (`PuzzleRegistry`) is the only mapping from type string to
implementation. `PuzzleRegistry.ENTRIES` holds `{label, scene, answer, input}` per type;
`PuzzleRegistry.PLANNED` lists the types the design expects next (`choice`, `combination_lock`,
`sequence`, `photo_task`, `compass_bearing`, `tilt_find`, `walk_steps`, `timed_search`,
`group_vote`) as a list, not a promise.

A puzzle view is a `Control` extending `PuzzleBase` (`engine/puzzles/puzzle_base.gd`):

- `configure(step)` is called by the host before the view is shown; a type overrides
  `_configure_step()` to change the input widget.
- `read_answer() -> Variant` declares the answer shape (`count_entry` returns an int).
- `answer_submitted(answer` is emitted; `show_feedback()` / `clear_feedback()` render the result.
- **A puzzle view never decides whether an answer is right.** `AnswerChecker.check()` compares the
  emitted answer with the step's `verify` block.

`game/puzzle_view/puzzle_host.gd` loads the scene by the registered path, calls `configure`, and
connects to `answer_submitted` through `has_signal()`, so a new type needs no change in the play
screen. An unknown type is a lint failure before play, and a defensive fallback label at play - a
panel that explains itself instead of a blank square.

## What it buys

- Story data cannot reference code, which is what makes ADR-0003 safe.
- Adding a type is four steps (documented in `docs/puzzle_types.md`) and the play screen does not
  change.
- The answer contract is testable headlessly: `tests/ui_checks.gd` builds every registered type
  from real story data and checks the answer it produces against the story's own `verify`.

## What it costs

- A puzzle type is app code: it ships with the app, so a new type means a new build, not a new
  story package.
- The registry, `AnswerChecker.METHODS` and the play screen's expectations must stay in step -
  which is why the checks build every registered type rather than a chosen few.

## When to revisit

If authors should ever ship a puzzle implementation inside a story, that is downloadable code and
collides with ADR-0003; it would need a sandboxing decision first. Until then, keep the type list
in the app.
