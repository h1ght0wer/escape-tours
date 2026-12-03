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
| *Write the log whether or not anyone is left to ask* | OI-20 (part) | A rolling `run-<n>.log`, flushed on a timer and on every error; the interval stays the open risk |
| *A mounted story pack is provisional, and the app stops offering what it cannot back* | OI-28 | Refuse a mount with no pack file behind it; validate-before-mount deferred to OI-27's fixture |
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


## Commit: *Write the log whether or not anyone is left to ask* (OI-20, part)

**Why this one second.** Small, self-contained, and it makes everything after it easier to diagnose: a device
test matrix (OI-21) and a real GPS plugin (OI-02) are both cases where the failure happens somewhere nobody is
looking at a console.

**What it does.**

- `Log.begin_run()` opens `user://logs/run-<n>.log` at boot and keeps the last `MAX_RUN_LOGS` (5), dropping
  older ones. Run numbers only ever go up.
- `flush_to_run_log()` rewrites that file from the ring buffer: every `FLUSH_SECONDS` (20 s) while something
  new is pending, immediately on any `Log.error()`, and on pause, focus-out and quit in `main/lifecycle.gd`.
- `user://logs/latest.log` keeps its exact old behaviour - *Save diagnostics*, the problem screen, a clean quit
  - so nothing that reads diagnostics today changed.
- `set_flush_interval()` exists so a check can prove the timer flushes rather than waiting 20 s in CI.
- Sorted by run number rather than by name, because `run-10.log` is newer than `run-2.log` and a name sort
  says otherwise.

**Choices made, and what was not done.**

1. **OI-20 stays open.** The original ask was "flush periodically, on unhandled script errors, and keep a
   rolling run log". Two of those three are done; the third is not available here - this engine build gives
   GDScript no hook for an unhandled script error, and I did not invent one. The entry was rewritten to say
   what remains: the *trigger*, and the fact that a crash now costs at most 20 s of lines. Review: if you
   consider the file half enough to close it, delete the entry; I would not, because the interval is the
   remaining risk and it has never been measured on a phone.
2. **`FLUSH_SECONDS` is 20 s, chosen as a starting value rather than a measured one.** A crash loses at most
   that much; a session rewrites a 400-line file at most every 20 s. Alternative: flush on every warn. Chose
   against it because a warn is common in a normal run (a refused save, a stale gate) and a phone pays for it.
   Review: measure it on a device (OI-21) and change the constant - the OI-26 rule is that a limit like this
   gets measured, not guessed, and I have not measured this one.
3. **An error flushes; anything else waits for the timer.** Because the line that explains a crash is usually
   the error that precedes it.
4. **`set_flush_interval()` is a public method on an autoload.** It is test-facing. Alternative: keep the
   interval a const and drop the timer check. I would rather the timer be proven than assumed; flag it if you
   would rather it were `#ifdef`-free but private with a friend check.
5. **`begin_run()` is public and a check calls it several times** to prove the rolling rule and the numbering.
   Alternative: a private helper plus a fake directory of files. Public won because the "start a new run" action
   is real behaviour, not a test scaffold.
6. **`Array[String]` inside `_prune_run_logs()`.** `PackedStringArray` has no `pop_front()` in this engine build
   - the first attempt failed to compile and took the whole `Log` autoload down with it, which showed up as
   `'Nil'` errors across unrelated checks. ADR-0013 again: this build's API is checked, not assumed.

**Verified.** `tools/run_checks.sh` green: lint OK, schema 84, engine 316 (was 304), relay 167, UI 243, l10n 8,
no `SCRIPT ERROR` or `Parse Error`. New case: `tests/engine_checks.gd::_check_run_logs()` - a line reaches the
file without being asked for, an error flushes itself, the timer flushes on its own, only the last few runs
survive, a new run never reuses a number, and the check leaves no run logs behind.

**Still unproven.** No crash was actually caused - the checks prove the file is written without being asked
for, not that a killed process leaves a readable file. That needs a device (OI-01, OI-21). The interval has not
been measured against a phone's storage behaviour either.



## Commit: *A mounted story pack is provisional, and the app stops offering what it cannot back* (OI-28)

**Why this one third.** It was the smallest open item that a PC-only run can actually prove, and it sits under
the download path the next items depend on.

**What it does.**

- `StoryPack.record_mount(story_id, story_dir)` is now the mount half of `load_pack()`. It refuses to remember
  a mount when no pack file sits at `LocalStoryStore.pack_path(story_id)` or when the mounted folder has no
  `story.json`, so a mount is always a fact with a file behind it. `load_pack()` ends by calling it, and its
  "already loaded" shortcut now re-checks the mount instead of trusting it.
- `StoryPack.is_mounted_usable()` is what every read of a mount goes through; `loaded_story_ids()` is the list.
- `Catalog.reap_gone_stories()` runs at the start of `entries()` and `story_ids()`: it unloads a mount whose
  pack file is gone, drops an entry marked installed whose folder is gone (reported through
  `rejected_entries()`, so the story browser says why the story vanished), and emits `catalog_changed` when
  anything went. `is_installed()` uses the usable check, and `story_dir_for()` answers `""` for a provisional
  mount rather than the `res://` folder it mounted - which is what makes `Session.load_story()` report an
  unknown story instead of opening a folder that no longer has a story in it.

**Choices made, and what was not done.**

1. **The recommended half was taken: treat the mount as provisional rather than validate before mounting.**
   Validating before mounting needs a pack to validate, and no `.pck` can be built in this environment -
   `~/.local/share/godot/export_templates` is empty, so `godot --export-pack` is not available. That half is
   now written into OI-27 as something its fixture `.pck` must cover, so it is not lost.
2. **`story_dir_for()` returns `""` rather than falling back to `res://content/stories/<id>`.** Falling back
   would have answered with the very path the vanished mount pointed at - the lie the issue was about.
3. **A mount with no pack file behind it is refused rather than repaired.** Alternative: try to re-mount from
   the pack path. That is what `load_pack()` does on its next call; remembering a broken mount is what caused
   the original symptom.
4. **`record_mount()` is public**, so a check can create the mount state the rule reads. It validates, so it
   is not a back door: it cannot record a mount the app would not have made itself. Review: if you would
   rather it were private, the check needs a different way in - which is the same reason there is no test for
   a real mount today.
5. **The check stands in for a `.pck` with a plain file at the pack path.** What the rule reads is whether a
   pack answers for the mount, not what is inside it. Review: replace the stand-in when OI-27's fixture exists.
6. **`_entries.remove_at()` rather than `remove()`.** `Array[Dictionary]` in this build has only the former -
   the first attempt failed to compile and took the whole `Catalog` autoload down, showing up as `'Nil'` errors
   elsewhere (ADR-0013 again).

**Verified.** engine 332 (was 316) via `tests/engine_checks.gd::_check_provisional_packs()`;
`tools/download_smoke.sh` re-run because `story_store/` moved - DOWNLOAD SMOKE OK, unchanged at 39 assertions.

**Still unproven.** No real `.pck` was mounted, so the mount path itself (`ProjectSettings.load_resource_pack`)
is still exercised only by the download smoke's 404 half. And `res://` still shows a mounted folder until the
app restarts - this closes what the app *offers*, not what the engine has loaded.


