# Decisions taken without a reviewer present

Written 2026-02-12/13 while the project owner slept, on the instruction: *keep working through the
outstanding issues, take the recommended choice, and write down every decision for review later*.
Nothing here is a rule yet - guidelines §13 says a rule that had to be followed twice goes into
`guidelines.md`, and a decision that changes how something is built gets an ADR. Each entry below is
therefore marked **for review** with the alternative that was not taken, so the owner can confirm,
rewrite or revert it.

Read top down: the entries are in commit order, newest work last.

## How to review one entry

Each entry names: the issue it closes, what was changed, the choice made, the alternative that was
rejected and why, what was verified (with the command), and what is still unproven. `git log --oneline`
maps an entry to a commit; `git show <commit>` shows the diff.

## Index

| Commit (subject) | Issue | Decision to confirm |
| --- | --- | --- |
| *Give every save a shape version, and refuse what this build cannot read* | OI-17 | A save this build cannot read is never overwritten automatically; only a named button discards it |
| pending | OI-20 | The log flushes on every error and keeps a rolling `run-<n>.log` |
| pending | OI-28 | `Catalog` drops a mounted pack whose file is gone |
| pending | OI-32 | A host that recreates its room resumes from its own save |
| pending | OI-03 | A rationale screen is shown before the OS permission prompt, with a settings re-ask |
| pending | OI-25 | Pipeline configuration added; remote repository left open |

## Commit: *Give every save a shape version, and refuse what this build cannot read* (OI-17)

**Why this one first.** OI-32 - a group whose relay restarted resumes on the step its host reached - is the
next group-play fix, and it is the first thing that ever makes group play read a save. The OI-17 entry said so
itself: "group play does not read a save today, which is the only reason this is latent". Closing OI-17 first
was the order the issue list recommended, not a new idea.

**What it does.**

- `SaveStore.SCHEMA_VERSION` (1) is what every save now writes; `SHAPE` and `DEFAULTS` name the fields a v1
  save must carry; `migrate()` walks an older file up through the `_upgrade_to()` steps and fills what it never
  wrote. A file whose `schema_version` is newer than this build is refused, naming both versions.
- `read_save()` is the reporting path: `{ok, reason, story_id, schema_version, saved_at, state, progress}`.
  `load_progress()` stays as the runtime-facing read and returns `{}` for anything unusable, so the existing
  callers did not have to change.
- Refusals, each naming which case it is: a newer shape, unparseable JSON, an empty file, a field of the wrong
  kind (`"state": "not an object"`), and a file naming a different story. A JSON number read into an int field
  counts as a match rather than a defect - `JSON` yields floats in this engine.
- **A refusal never deletes.** `can_overwrite()` refuses the write when the file on disk is newer or
  unreadable, so none of the automatic writes - pause, focus-out, quit, each solved step - can put a step-one
  story over a file this build cannot read. `Session.resume_saved()` reads the save *before* it starts a story
  and drops the runtime if the restore fails, for the same reason.
- The only way such a file goes is the player pressing *Start again and discard the unreadable save* on the
  problem screen (`Session.discard_unreadable_save()`), which itself refuses when the save reads fine. Pressing
  it starts the story from its first step.
- New UI rows (en + da): `PROBLEM_STATUS_SAVE`, `PROBLEM_SAVE_HINT`, `PROBLEM_DISCARD_SAVE`,
  `PROBLEM_DISCARD_HINT`. A save problem no longer shows `PROBLEM_HINT` ("Your progress is saved") and no
  longer shows the story reload button, because neither fixes a save.

**Choices made, and what was not done.**

1. **`load_progress()` kept next to `read_save()`.** Alternative: one function only. Kept because three call
   sites want just the state, and a caller that cannot explain the reason is what `read_save()` is for. Review:
   collapse them if you would rather force every caller to handle the reason.
2. **A missing field is migrated; a field of the wrong kind is refused.** Alternative: default both, which
   would let `"state": "…"` resume as an empty game and lose the player's progress quietly.
3. **No `schema_version` means "the shape from before saves named their version"**, upgraded to v1 rather than
   refused. Alternative: refuse. Refusing would break every save the previous build wrote, for files that are
   otherwise identical. `_upgrade_to()` is where a real rename will go, and there is no such rename yet - the
   function is the seam, not a claim about history.
4. **`save_progress()` reads the file before writing it.** One extra small read per automatic save. Alternative:
   cache blocked ids in memory. The read won because a save that is newer has to stay protected however the
   app arrived there. Review: cache it if save frequency ever matters.
5. **The discard restarts the story immediately.** Alternatives: a Settings list of broken saves, or moving the
   broken file aside automatically. Immediate restart was chosen because the player pressed "start again", and a
   file moved aside is a second thing to explain. Review: if you would rather keep the broken file for support,
   this is the decision to revisit.
6. **A save refusal does not go through `Session._refusal()`.** It says nothing about whether the story is
   downloadable, so `kind` stays `REFUSAL_NONE` and a new `save_problem: true` travels through
   `ScreenBase._open_problem_screen()`. That keeps a broken save from being dressed up as a catalog or
   app-version problem - the rule OI-30 closed.
7. **`JSON.new()` with `parser.parse()` instead of `JSON.parse_string()`.** The static form prints an engine
   `ERROR: Parse JSON failed.` line, and guidelines §14.1 asks for no new parse-error lines in check output. A
   deliberately corrupt save is something the app reports in its own words.


**Verified.** `tools/run_checks.sh` green: lint OK, schema 84, engine 304 (was 274), relay 167, UI 243 (was
224), l10n 8, no `SCRIPT ERROR` or `Parse Error` in the output. The new cases are
`tests/engine_checks.gd::_check_save_shapes()` and `tests/ui_checks.gd::_check_an_unreadable_save_says_so()` -
the second walks the menu's Resume button, so it checks the routing a player meets rather than a return value.
`docs/ops/testing.md` counts updated, a manual "break a save on purpose" step added, `user://saves/` in
`docs/ops/running_locally.md` describes the refusal, guidelines §9 got the rule, and OI-17 moved into *Closed
recently*.

**Still unproven.** No real save written by an older build exists, so the migration path is proven against a
fixture file rather than against an upgrade. The four new Danish rows were written by the same person as the
code and need the native read-through OI-22 already asks for. Group play still never reads a save, so none of
this is exercised by a room yet - that is OI-32, next.

