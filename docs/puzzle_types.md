# Puzzle types

A story step names a puzzle by string, and `engine/story/registry.gd` (`PuzzleRegistry`) is the
only place that maps that string to an implementation. Story JSON never references a script
path, so an author cannot wire up something that does not exist: `StoryValidator` rejects an
unknown type and `tools/story_lint.gd` reports it before a player ever sees it.

## Registered types

| Type | Scene | Answer the view emits | Keyboard |
| --- | --- | --- | --- |
| `count_entry` | `engine/puzzles/count_entry/count_entry.tscn` | integer | number pad |
| `text_entry` | `engine/puzzles/text_entry/text_entry.tscn` | string | keyboard |

`PuzzleRegistry.PLANNED` lists the types the design expects next (`choice`, `combination_lock`,
`sequence`, `photo_task`, `compass_bearing`, `tilt_find`, `walk_steps`, `timed_search`,
`group_vote`). They are a list, not a promise; adding one is the four steps below.

## The contract a puzzle view must satisfy

A puzzle view is a `Control` that extends `PuzzleBase` (`engine/puzzles/puzzle_base.gd`):

- `configure(step: StoryStep)` is called by the host before the view is shown. Override
  `_configure_step()` to change the input widget (numeric pad, choice buttons, sequence slots).
- `read_answer() -> Variant` returns the answer to check. The base returns the text field;
  `count_entry` returns an int. This is where a type declares its answer shape.
- `answer_submitted(answer)` is emitted when the group submits. **A puzzle view never decides
  whether an answer is right.**
- `show_feedback(ok, message)` / `clear_feedback()` render the result the runtime produced.

`game/puzzle_view/puzzle_host.gd` loads the scene by path, calls `configure`, and connects to
`answer_submitted` through `has_signal()` - so a new type needs no change in the play screen.

## Where correctness lives

`engine/story/answer_checker.gd` compares the emitted answer against the step's `verify` block:

| Method | Story JSON | Accepts |
| --- | --- | --- |
| `equals` | `{"method": "equals", "expected": "lygten", "case_insensitive": true}` | string or number; numbers typed into a text field still match a numeric expectation |
| `count` | `{"method": "count", "expected": 9}` | same as `equals`; the name says what the group is doing |
| `range` | `{"method": "range", "min": 6, "max": 9}` | anything numeric, including `"7.5"` |
| `sequence` | `{"method": "sequence", "expected": ["left", "right", "left"]}` | an array, compared in order |
| `set_equals` | `{"method": "set_equals", "expected": ["a", "b"]}` | an array, compared ignoring order |
| `choice` | `{"method": "choice", "options": ["a", "b"], "expected": "b"}` | the chosen option |
| `manual` | `{"method": "manual"}` | always accepted: the group confirmed it out loud and the phone only records that |

An unknown method is a failure with a reason (`unsupported verify method 'x'`), never a silent
pass - a story that cannot be checked is a broken story, and the player should not be the one
to notice.

## Adding a puzzle type

1. `engine/puzzles/<type>/` with `<type>.gd` (extends `PuzzleBase`) and `<type>.tscn`.
2. One entry in `PuzzleRegistry.ENTRIES`: `label`, `scene`, `answer`, `input`.
3. If the answer shape is new, add a `verify` method to `AnswerChecker.METHODS` and a case in
   `AnswerChecker.check()`.
4. Add a step that uses it to a story, then run `tools/run_checks.sh`: the lint proves the
   story resolves to the type, and `tests/engine_checks.gd` proves the answer contract.