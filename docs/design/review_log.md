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
| *A re-hosted room resumes where its phone left it* | OI-32 | A recreated room is seeded from the host's own progress, and `restore_state().ok` means "this state fits this story", not "this gate is satisfied" |
| *Explain a permission before this phone is asked for it* | OI-03 | The explanation is marked seen as it appears, not when *Continue* is pressed; a phone that already refused is not interrupted and Settings is where that refusal is found again |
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



## Commit: *A re-hosted room resumes where its phone left it* (OI-32)

**Why this one now.** OI-17 was closed first precisely because this one was coming: a host that resumes a room
from a save has to be able to say "this save is not readable" instead of announcing a step it cannot back. The
issue list said so in its own text, and ADR-0017 named this fix as its option C and refused to assume it.

**What it does.**

- `Session._resume_recreated_room()` runs on the `room_renewed` kind `recreated` and seeds the new room from
  this phone's own progress, in this order: the runtime it is still standing on; otherwise the save it wrote for
  that story, read through `SaveStore.read_save()`; otherwise nothing, and the room keeps its lobby and its
  Start button.
- The recovered cursor goes into `client.announce_started(state, progress)` **before** `story_started` is
  emitted, so the step arrives under ADR-0015's rule that the host's cursor is the room's truth. The room is
  told it has already started, which is what `tools/net_probe.gd` asserts on a real socket.
- `Session._sync_member_with_room()` now also runs from `_on_room_ready`, not only on a rejoin. A phone that
  joins a room that has already started is put on the group's step instead of waiting in a lobby for a cursor
  nobody will publish until somebody presses something. `announce_started()` had promised this in its own doc
  comment; the code did not do it.
- Two new team-feed rows (en + da): `NET_ROOM_RESUMED`, which names the live room code because it is the line a
  screen is left showing after "this phone started a new room: %s", and `NET_ROOM_RESUME_FAILED`.
- `StoryRuntime.restore_state()` answers a narrower question than it used to. `ok` now means "this state fits
  this story"; a step whose gate is not satisfied is a successful landing with `gate_ok: false` and
  `gate_reason`, because `enter()` already emitted `gate_blocked` and the play screen shows the clue and its
  authored fallback. A refusal is still a refusal: a state for another story, or a step this story does not have.
- `tools/net_probe.gd` grew the parts that make the claim provable between two processes: the survivor starts
  the story and walks to a step that is not the first one (`confirm_presence()` where a gate blocks it, the way
  a group would), writes that step to `user://net_probe_step.txt`, re-hosts after the relay is killed, and
  asserts its own resumed step, the room's `started` flag and the room's cursor. The joiner reads the step file
  and fails if it lands anywhere else. `tools/net_smoke.sh` scenario 3 now runs the survivor with
  `-- --drop-runtime` and cleans up both files.



**Choices made, and what was not done.**

1. **Runtime first, save second.** Alternative: always read the save, one source for both cases. Rejected
   because the runtime is the copy this phone is actually standing in, and a save written earlier in the same
   story would move a group *backwards*. The save is used exactly when there is no runtime - which is what a
   phone that restarted looks like, and is the case the net probe now forces. Review: the ordering is one `elif`.
2. **`restore_state()` was fixed rather than special-cased in `Session`.** This is the widest-reaching change
   in the commit. Standing at a clue the group has not opened is a place a player can be, and the old semantics
   refused it - which meant `resume_saved()` refused a solo player who had saved standing at a gated step, and a
   resume that ends in refusal is the one shape that puts a save at risk (OI-17). Alternative: keep `ok` as it
   was and let the group-resume path ignore a blocked gate. Rejected because the trap was never group-specific.
   Review: if you would rather `restore_state()` kept its old meaning, the callers that read `ok` as "playable"
   are `resume_saved()` and `_resume_recreated_room()`, and both would need the gate question back.
3. **A failed announcement is a warning, not a reversal.** Mirrors `start_group_play()`, which has always warned
   and gone on playing: this phone is back on its step whatever the relay did with the message, and the cursor it
   publishes on its next press carries it. Alternative: refuse the resume. Rejected because it would throw away
   a step this phone demonstrably has, over a transport failure.
4. **A resume failure is a feed line, not a problem screen.** `last_problem` is recorded for the diagnostics a
   support request copies, and the group is told on the feed. Alternative: route it through `report_problem()`
   like a story refusal. Rejected for now because the host's next move is not a download or a reload - it is
   Start, which is a player choosing to start the story again. That is the difference from OI-17's rule, which
   forbids the app doing it unasked. Review: the weakest of these decisions. A screen that says "this room
   cannot be resumed" with an explicit *Start again* button is the alternative worth weighing.
5. **`NET_ROOM_RESUMED` carries the room code.** A screen keeps one feed line, and the resume line arrives after
   the "new room" line, so a sentence naming only progress would hide the one thing a group has to read out
   loud. That changed what an existing check could assert:
   `tests/ui_checks.gd::_check_reconnecting_is_not_a_dead_end()` now clears the save first, so it stays the
   plain "nothing to resume, the lobby says which code is live" case it was written for. Review: if you would
   rather both lines survive on screen, that is a `Hud`/`Lobby` feed change rather than a Session one.
6. **Probes exchange the reached step in a file** (`user://net_probe_step.txt`) instead of the script asserting
   a hard-coded step id. A probe that asserts `'windows'` tests the fixture; a probe that compares against what
   the other process actually reached tests the behaviour. It is a new `user://` file, so it is on ADR-0011's
   table and in `docs/ops/running_locally.md`.
7. **Scenario 3 proves the save-only shape over real WebSockets; the live-runtime shape is proven in UI checks.**
   Running scenario 3 twice - once without `--drop-runtime` - would cover both over sockets, at the cost of the
   longest scenario's runtime. Review: worth adding if the run time is acceptable.
8. **The two ADRs were amended rather than rewritten.** ADR-0011's "group play does not depend on these files"
   and ADR-0017's "a relay restart costs a group its step" are both narrower than when they were written, and
   each now carries an *Amendment (OI-32)* section instead of being edited in place, so what was decided then is
   still readable.



**Verified.** `tools/run_checks.sh` green: LINT OK, SCHEMA LINT OK (84), `PASS [engine] 332`, `PASS [relay]
167`, `PASS [ui] 264 checks` (was 243), `PASS [l10n] 8`, no `SCRIPT ERROR` or `Parse Error` in the output.
`tools/net_smoke.sh` printed `NET SMOKE OK` with scenario 3 reading:

```
probe[survivor] story started at step 'brief'
probe[survivor] the story is at step 'windows' with 1 players
probe[survivor] leaving play, so only the save on disk is left to resume from
probe[survivor] room renewed: {"code":"7GVWUS","i_am_host":true,"kind":"recreated","old_code":"ZNWNGH",...}
probe[survivor] room 7GV-WUS resumed on step 'windows' with 2 players after recreated
probe[joiner] joined room 7GV-WUS as peer 855583152, 2 players, on step 'windows'
```

- the survivor's runtime was gone before the relay was, so `windows` came back from the save on disk;
- the room's own `room_state` carried `started` and the cursor at `windows`, which `_check_resumed_room()`
  asserts rather than infers;
- the joiner had never been in the room, knew only the code file and the step file, and landed on `windows`
  through `Session._sync_member_with_room()`.

The new UI case is `tests/ui_checks.gd::_check_a_recreated_room_keeps_its_step()`: the live-runtime shape, the
save-only shape (with the solved-step count carried, not just the step id), and the nothing-to-resume shape,
each checked as a screen - which screen the player is on, what the feed says, and that no raw key leaked.

**Still unproven.**

- A phone that the OS killed and the owner restarted is the case this exists for, and it is still only
  simulated: the survivor *chooses* to leave play. Whether a real device's save is intact after being killed
  mid-step is OI-21's list, and no device was involved here.
- Two windows on one laptop share one `user://`, so the probe's save and the app's save are the same file
  (ADR-0011 already says so). A real second phone has its own save and its own step, and the group's step is
  only as good as the host's - measured on phones not done.
- A member that is standing in the room while the host re-hosts gets the new cursor through `room_state`, which
  the net probe proves over a socket; what it *looks* like on that phone - a story that moves under it - has
  only been seen in headless screens.
- The same save now serves a solo resume and a group's room resume for one story. If a player starts a solo run
  of a story whose group room died, the group's step is what it resumes from. Written into ADR-0011's amendment
  as a cost rather than discovered later, but not measured.
- `NET_ROOM_RESUME_FAILED` offers nothing to press. The host's moves are Start (a deliberate restart, which does
  write a fresh save) or leaving the room. Whether that deserves its own screen is choice 4 above.
- The `recreated` room is still a new room with a new code: a group that cannot read out a code still cannot
  find each other. Unchanged by this commit, and the reason OI-10 and OI-08 are still open.



## Commit: *Explain a permission before this phone is asked for it* (OI-03)

**Why this one now.** It is the last item on the list that can be finished on a laptop at all: everything else
still open needs a device, a release build, or a relay that outlives its group. It also belongs next to OI-32 in
kind - one is what a group is told about the step it reached, this is what a player is told about a request the
operating system is about to make on their behalf.

**What it does.**

- `PermissionFlow` stopped carrying a `rationale_text_id` that no code could resolve. Each permission now has a
  `label_key` and a `rationale_key`, both `l10n/ui.csv` rows in en and da, plus `rows_for_manifest()`,
  `unasked_rows()`, `status_key()`, `status_text()` and `may_be_asked()`. Which permissions a screen shows is
  read from the loaded story's manifest, never from a list a screen keeps by hand (ADR-0007).
- `App._go_to_story()` decides which screen a started story gets: its play screen, unless the story needs a
  permission whose state is `UNDETERMINED`, in which case `ui/screens/permissions.gd` comes first - one row per
  permission this story needs, with its name, what this phone's OS has already said about it, the sentence saying
  what it is for, and an *Ask* button only for a state that can still be asked. Nothing on the way there calls
  `Sensors.request_permission()`; the check asserts that.
- The story is marked explained (`App._permissions_explained`) **as the screen appears**, not when the player presses
  *Continue*. Alternative: mark on *Continue*, so a player who walks away gets the explanation again next time.
  Rejected: a room restart and a rejoin navigate through the same function, and pulling a group that is already
  playing back onto a sensor screen is the interruption this decision exists to avoid. The cost is written into
  ADR-0018: a player who leaves the explanation without asking is not told again this run.
- `ui/screens/settings.gd` gained the permissions list: every permission this app declares - not only the ones the
  story in hand wants - with what this phone said about each, and *Ask again* only for the ones it has not answered
  or has refused. An allowed permission offers nothing.
- `MockProvider` answers three permission states instead of one: `_permission_states` defaults to `GRANTED`,
  `set_permission_state()` puts it elsewhere, and `request_permission()` records that an ask happened. `Sensors.dev_set_permission()`
  and `Sensors.dev_reset_permissions()` are the check-facing seams; `godot --path . -- --unasked-permissions`
  starts a run in the state a phone bought today is in. Neither is written to `user://dev_sensors.json`: the next
  run should start from a phone that already said yes, not from a refusal somebody simulated an hour ago.
- Twenty new `l10n/ui.csv` keys in both languages, and `tests/l10n_checks.gd::_check_permission_rows()`, because
  those rows are data in a const dictionary and the `tr("KEY")` scan cannot see them: a missing one would put a raw
  key on the one screen this flow exists to have in front of the OS prompt.


**Choices made, and what was not done.**

1. **A screen of its own, not a panel over the play screen.** Alternative: keep the story visible behind a
   dialog. Rejected: the sentence has to be read before the player decides about their own phone, and a group
   that is already playing never sees this screen at all, so nothing is taken away from them.
2. **A refusal does not interrupt play.** Alternative: show the explanation at every story opening until the
   permission is granted. Rejected: that is a prompt the player cannot dismiss. ADR-0008 already makes a sensor
   gate a fallback the author wrote, and `harbour_windows` gates carry `manual_confirm`, so a phone that says no
   still plays the story with the group confirming a place out loud.
3. **The rationale is app text, not story text.** Alternative: a `text_id` in the story pack. Rejected: the app
   is the one asking, and a pack missing such an entry would put a raw key in front of the OS prompt - the
   sentence this whole change exists to have there.
4. **The simulated answer to being asked is always yes**, and a refusal is something a developer puts on the
   phone with a dev aid. Alternative: simulate the operating system's refusal behaviour. Rejected: that would be
   inventing device behaviour (guidelines §8), and what a real OS does after a refusal stays with OI-02 and
   OI-21.
5. **Only a manifest drives the screen.** Alternative: intercept at the step that measures. Deferred: a step that
   needs a capability its story never declared - a `photo_task` in a story with no `camera` in its manifest -
   still reaches the OS prompt with nothing in front of it. ADR-0018 names where that would have to move.

**Verified.** `tools/run_checks.sh` ends `ALL CHECKS PASSED`, `RUN_CHECKS_EXIT=0`; `PASS [ui] 286 checks` (was
277) and `PASS [l10n] 9 checks` (was 8); engine 332 and relay 167 unchanged. What the new UI case asserts is the
order rather than the widget: at the moment the explanation screen is on screen, `Sensors.permission_state("gps")`
is still `UNDETERMINED` and nothing has been asked of the phone; the ask happens when the check presses the
screen's own button, and the screen answers with what the phone said. Then a phone set to `DENIED` opens its story
without a second explanation, `App.open_settings()` shows the row and its *Ask again*, pressing that moves the
state, and an allowed permission offers nothing. The l10n case resolves every declared permission's label, rationale
and state row in both languages.

**Still unproven.**

- No real operating system prompt was ever rendered. Whether Android offers again after a refusal, what iOS does
  with `NSLocationWhenInUseUsageDescription` after one, and what a *don't ask again* looks like in this screen's
  wording are device behaviours (OI-02, OI-21).
- The screen knows only what the manifest declares. Whether a story can acquire a capability mid-play is
  unanswered, and if it can, the explanation has to move from a story-opening screen to the step that needs it.
- Permission state lives in memory here. Nothing was seen on a device where the state outlives the app, and the
  `permission_changed` signal redrawing the Settings row is only exercised in headless screens.
- A group whose member refused location while the story gates on places: the fallback path is proven step by
  step (ADR-0008) but never in a room with two phones - that walk is OI-21's list.
- The screen has no *Back*: `App.go()` replaces, so leaving it means going through the lobby. The one-deep stack is
  OI-05, unchanged by this commit.
