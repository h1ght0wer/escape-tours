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
| *Stop trusting the platform for the keyboard height* | OI-33 | The keyboard height is measured *and* assumed; a phone that reports nothing still gets its field scrolled, at the cost of a slightly-high scroll on platforms that do resize |
| *Give the field somewhere to scroll to* | OI-33 | Headroom under the column, not a better guess at the keyboard height; the check states the keyboard height itself instead of borrowing the fix's assumption |
| *Compile the iOS export on an Apple runner* | OI-04 (part) | CI compiles the exported iOS project unsigned for the simulator, and the preset carries a placeholder team id rather than Apple secrets |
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

## Commit: *Stop trusting the platform for the keyboard height* (OI-33)

**Why this one now.** The v0.2.1 keyboard fix was reported back as still broken on the user's phone:
`DisplayServer.virtual_keyboard_get_height()` returns 0 with the keyboard open and the window never
resizes (Godot issue #66303 - the Android IME is drawn over the window, and the engine's resize setting
is not honoured on that device). v0.2.1's scroll keyed off exactly that number, so on that phone it never
ran. A fix that depends on one platform API being honest is the bug, not a workaround for it.

**What it does.** `ScreenBase` now measures the keyboard height from the window shrinking when a field
takes focus, keeps that measurement in a `static` value that outlives the screen which measured it, and -
when nothing is ever reported or measured - scrolls the focused field above `ASSUMED_KEYBOARD_HEIGHT`
(420 design pixels) anyway. The tracking window that expires after 30 frames on a platform that reports a
height is kept alive on a platform that does not, because on the broken phone the IME can open seconds
after the field took focus. `tests/ui_checks.gd` gained a case that focuses the settings name field and
the dev-only relay field and asserts each one's bottom sits above the keyboard line.

**Decisions made, and the alternatives.**

1. **Assume a height rather than detect the keyboard.** Alternative: a JNI probe for the IME's own
   visibility. Rejected for now: it needs platform code this project does not have, and the assumed
   height fails safe - the worst case on a platform that *does* resize is a scroll a little higher than
   strictly needed, which costs the player nothing visible.
2. **The measurement is `static`, not per-screen.** Alternative: re-measure on every screen. Rejected:
   the keyboard is the same IME for every screen, and the screen that measured it may be freed by the
   time the next one needs the number.
3. **No `project.godot` display overrides.** The attempted `content_scale_mode` / `keyboard_shrinks_viewport`
   overrides were dropped: the failing device never resizes its window at all, so nothing in the display
   section changes what that device does, and Godot's Android defaults are already sane. Leaving them out
   keeps the project file a smaller diff to review.

**Verified.** Headless: the new UI case passes with the platform reporting no keyboard height at all -
the headless `DisplayServer` is exactly the broken phone's situation, 0 forever - and the field is still
scrolled above the assumed keyboard line. `tools/run_checks.sh` as a whole: see the release note for the
run this ships in.

**Still unproven.**

- 420 design pixels is a guess at a typical phone keyboard (roughly a quarter of a 1920-tall viewport).
  Whether it is the right number on the failing phone can only be answered on the device (OI-01's
  matrix); if the field still hides, that one constant is the knob.
- Whether the measured path ever fires on the broken phone (i.e. whether the window truly never resizes
  there) is unobserved; the assumed path is what carries the fix if it does not.

*Superseded by the entry below: the field was still hidden, and the assumption turned out not to be the
problem.*


## Commit: *Give the field somewhere to scroll to* (OI-33, second report)

**Why this one now.** The keyboard fix came back reported broken a second time: on the phone the relay
field on Settings is still under the keyboard. Instead of changing the number again, the screen was
measured headless at a phone-shaped viewport with a scratch scene, and the numbers said this fix could
never have worked there - for two reasons, neither of which was the keyboard height.

**What it does.**

- `ScreenBase` builds a spacer at the end of `column` (`KeyboardHeadroom`) and sizes it while a field holds
  focus (`_set_keyboard_headroom`). It is the content that was missing *below* the field: a `ScrollContainer`
  clamps `scroll_vertical` to `content - container`, so a field with nothing under it cannot be lifted at all.
- The height the scroll uses is decided in one place, `_keyboard_coverage()`, best source first: a stated
  height (`forced_keyboard_height`), a window that already shrank for the IME (then nothing is subtracted -
  its bottom already clears the keyboard), a height the platform reports, and otherwise a fraction of the
  viewport actually in use (`KEYBOARD_FALLBACK_FRACTION` 0.42, floor `KEYBOARD_FALLBACK_MIN_HEIGHT` 420) and
  only on a platform that can have an IME. On a desktop the answer is 0 and nothing scrolls.
- Reported and measured heights are converted device px -> design px (`_design_scale`, `_device_to_design`)
  before they meet control rectangles, because `canvas_items` stretch scales by `min(window / base viewport)`.
- `_scroll_above_keyboard()` aims at the keyboard line - `viewport bottom - coverage`, plus
  `KEYBOARD_SCROLL_MARGIN` - instead of nudging away from a value the clamp has already pinned, and tracking
  ends when the focused field loses focus, which is what puts the spacer away too.
- `tests/ui_checks.gd::_check_keyboard_scrolls_the_focused_field_above_it()` was rewritten (see the
  decisions). `_collect_scripts()` stopped walking `android/` - the build template Godot extracts on a gradle
  export, which carries the engine's own instrumented test scripts and cannot compile outside an engine
  build - and `tmp/`.

**Decisions made, and the alternatives.**

1. **Give the column headroom rather than hunt for the true keyboard height.** Alternative: keep tuning the
   assumed number. Rejected: measured at 1080x2400 the settings column offers 552 px of lift and the relay
   field cannot pass y=1930, so any keyboard taller than ~470 px is unreachable whatever the number says.
   Review: the spacer is scrollable empty space if a player swipes to the very bottom *while editing*, and
   sizing it to the shortfall rather than to the whole keyboard is the alternative if that reads badly.
2. **Gate the fallback on `OS.get_name()` Android/iOS.** Alternative: assume a keyboard everywhere, which is
   what v0.2.2 did. Rejected: it made every desktop scroll for an IME that does not exist, and it is what let
   the old check look green while the fix did nothing. There is no engine query for this -
   `DisplayServer.is_virtual_keyboard_supported()` is not in this engine build (the parser rejects the call),
   so the platform name is what gets asked (ADR-0013).
3. **Subtract nothing when the window already shrank.** Alternative: keep the old `max(reported, measured)`
   rule. Rejected: when the platform moves the viewport itself, subtracting again moves the field twice the
   distance it needs. Review: unobserved on the failing phone, so this one is reasoned rather than measured.
4. **The check states the keyboard height itself** (`ScreenBase.forced_keyboard_height`, a static override)
   rather than reading the constant the fix assumes. Alternative: keep asserting against
   `KEYBOARD_FALLBACK_FRACTION`. Rejected: that is the circularity that made the previous case unkillable, at a
   1920x1920 headless viewport where the assumption and the assertion landed on the same pixel. Review: it is a
   public static on a widget base class, which anyone could set by accident.
5. **The check resizes the root window to 1080x2400 and puts it back.** Alternative: run at the headless square.
   Rejected: 2400 design px is the viewport this bug is about, and at 1920 the clamp looks harmless.

**Verified.** `tools/run_checks.sh` ends `ALL CHECKS PASSED`, `RUN_CHECKS_EXIT=0`: LINT OK, SCHEMA LINT OK (96),
engine 336, relay 192, tls 17, `PASS [ui] 310 checks` (14 of them this case), l10n 9, no `SCRIPT ERROR` or
`Parse Error`. Killability was tested by hand: with the `_set_keyboard_headroom()` call commented out, three of
the four heights fail red -

```
FAIL [ui] the relay field clears a 1000 px keyboard on a (1080, 2400) phone
          (field bottom 1930 vs keyboard top 1400 (scroll 552, viewport 2400))
```

- the same three pass at the same viewport with the spacer in place;
- the 420 px case passed even *without* it, for the reason it always had: at max scroll the field lands at 1930
  and a 420 px keyboard's line is 1980, which is why the old pair of assertions could not have caught this;
- the desktop half asserts `scroll_vertical == 0` for a focused field, so the fallback cannot come back as a
  phantom scroll.

**Still unproven.**

- 0.42 of the viewport is what phone IMEs measure in general, not what *this* phone's IME measures, and whether
  the window-resize path ever fires there is still unobserved.
- The Android half has not been tested on the device. `export_presets.cfg` now has
  `gradle_build/use_gradle_build=true` and `gradle_build/target_sdk=34` (Android 15+ enforces edge-to-edge from
  targetSdk 35, where the manifest's `adjustResize` is a no-op), and that export now builds: from a tree with no
  `android/` at all, `tools/build_android.sh` installed the Gradle build template and produced
  `build/android-debug.apk`, which `aapt2 dump badging` reads as `app.escapetours` versionCode 3 / `0.2.2`,
  minSdk 24, **targetSdk 34**, and whose manifest carries `windowSoftInputMode=adjustResize` with
  `resizeableActivity=true`. The phone still has the older targetSdk 36 build on it: a Fairphone 6 appeared on
  `adb devices` and left the USB bus before `adb install` could run, so nothing here has been observed on
  hardware. `tools/device_keyboard_check.sh` is the adb half that measures what this entry assumes - the viewport
  Godot scales into, the installed APK's `targetSdk`, and the IME height in design pixels - verified here against
  a stub adb and against Godot's own viewport measurements (1080x2400 -> 1080x2400 design px, 1440x3120 ->
  1080x2340, 2400x1080 -> 4267x1920), with only a real phone missing from it.
- Safe-area insets are a roughness next to this: `SafeArea` *replaces* the designed 48 px bottom margin with the
  inset, so on a phone that reports none the scroll container reaches the true bottom of the viewport and there
  is no built-in clearance under the last row at all. Left alone here; worth its own decision.
- Whether the spacer's empty room reads as a bug to a player who scrolls to the bottom mid-edit has only been
  seen in numbers.


## Commit: *Compile the iOS export on an Apple runner* (OI-04, part)

**For review.** OI-04 closes with "an iOS export preset plus a decision on which sensors iOS will
actually serve in v1". Only the export half can be built without an Apple account, so this entry does
that half and leaves the sensor decision where it was.

**What it does.**

- `export_presets.cfg` gains the `iOS` preset: bundle id `app.escapetours`, version `0.2.2` / code 3 kept
  in sync with `application/config/version` (ADR-0015), `min_ios_version` 14.0, iPhone only, arm64,
  `export_project_only=true`, `include_filter="*.json"` for the same reason the Android preset names it.
- The plist keys `PermissionFlow` declares are declared there: `NSCameraUsageDescription` through Godot's
  own `privacy/camera_usage_description` - with its Danish row, which the export writes into
  `da.lproj/InfoPlist.strings` - and `NSLocationWhenInUseUsageDescription` through
  `application/additional_plist_content`, because this engine build has no preset option for location.
- `tools/build_ios.sh` exports it, writes `build/ios/.gdignore`, and on macOS compiles the project for the
  iOS simulator with `CODE_SIGNING_ALLOWED=NO`. Anywhere else it stops after the export and says so.
- `.github/workflows/ios.yml` runs that on `macos-14` with the same pinning as the other two workflows:
  the macOS editor binary by sha256, the templates by sha256 with only `templates/ios.zip` unpacked,
  `SKIP_CHECKS=1` because `ci.yml` already ran the suite.
- `tests/engine_checks.gd` gained `_check_platform_declarations()` - 13 checks: every Android manifest
  entry and every iOS plist key `PermissionFlow` names must appear in the preset that ships, both presets
  must report `App.app_version()`, and the iOS preset must carry a bundle id, a team id and an
  `.xcode.project` export path.

**The choices, and what was not taken.**

- *An unsigned simulator build.* A device build or an `.ipa` needs a real team id, a certificate and a
  provisioning profile, none of which exist here. The alternative - export the project and compile
  nothing - would not have caught a broken template, a bad plist or a missing simulator slice.
- *A path-filtered trigger.* Apple minutes cost ten times Linux minutes, and the native compile depends
  on the preset, the project settings and the plugins; a `.gd` change lands in the `.pck`, which the Linux
  suites already run. The alternative was running it on every push.
- *Outside `release.yml`.* The gate on a tag stays `ci.yml`, so an Apple runner can never hold back an
  APK or the relay image. The alternative was a release that fails because a Mac image was slow.
- *A placeholder team id in the preset* rather than a secret: with `export_project_only=true` it is never
  consulted for a simulator build, and the engine refuses an empty one outright.

**Verified, on Linux.** `SKIP_CHECKS=1 tools/build_ios.sh` exported `build/ios/escape-tours.xcode.xcodeproj`
(441 MB) and exited 0 with the "not macOS" message. In the export: `escape-tours.xcode-Info.plist` carries
`NSCameraUsageDescription`, `NSLocationWhenInUseUsageDescription` and `UIRequiredDeviceCapabilities: wifi`;
the Danish camera sentence is in `da.lproj/InfoPlist.strings`; `project.pbxproj` reads
`PRODUCT_BUNDLE_IDENTIFIER = app.escapetours` and `IPHONEOS_DEPLOYMENT_TARGET = 14.0`; the scheme
`escape-tours.xcode` is shared. `tools/run_checks.sh` ends `ALL CHECKS PASSED` with `PASS [engine] 352
checks` (13 of them these), `PASS [ui] 310`, no `SCRIPT ERROR` or `Parse Error`. `bash -n` clean on
`build_ios.sh`, `build_android.sh` and `device_keyboard_check.sh`; all three workflows parse as YAML; the
pinned macOS digest is the sha256 of the downloaded 161 MB release asset.

**Still unproven.** The Apple half entirely: `xcodebuild` has never compiled this project, so simulator
slice coverage, the renderer the simulator picks and the artifact upload are untested - the first run of
`ios.yml` is the test. `plutil`, `shasum -a 256` and `-derivedDataPath` are written from documentation.
And the placeholder team id stays one until someone with an Apple account puts the real id in the preset
and boots this onto a phone.

**What the first run said (8 December 2026).** It ran, and the guess about runners was the wrong one:
`ios.yml` asked for `macos-14`, which left the GitHub Actions image list on 2 November 2026, so the job was
cancelled roughly a second after being queued - `conclusion: cancelled`, no steps, no log to read. The
`ci.yml` run on the same push was green, which is the part that was worth proving: the 13 new preset checks
pass on a clean checkout, not just against this machine's `build/` directory. The label is now `macos-15`,
the older of the two images still offered, because the preset deploys to iOS 14 and the Godot 4.6 iOS
template predates the Xcode generation `macos-26` carries. Everything in the paragraph above is still
unproven - a cancelled job proved nothing about the export, only about the runner label.

**The second run, and the difference between a log and a step list.** With `macos-15` the job reached every
step and failed inside the export step: engine installed, templates installed, Xcode reported, nothing
exported. `GET /actions/runs/<id>/logs` answers `403` without a signed-in account and `gh` is not installed
here, so the one line that would have settled it was not readable. Two things changed. The workflow now
tees `tools/build_ios.sh` to `build/ios-build.log` and uploads `ios-failure-diagnostics` on failure - that
log, the template directories, `build/ios` and the runner's Xcode for anyone who can sign in. That turned
out not to be enough: the artifact zip answers `401` and the job summary endpoint `404` to a signed-out
request even on a public repository, so a failure now also prints a `::error::` annotation - the tail of
the log, the template directory, `build/ios` - because annotations render on the public run page and
nothing else does. And
the templates directory became per-OS: the job had symlinked them into `~/.local/share/godot/export_templates`
because that is where this machine keeps them, but Godot's macOS port implements `get_user_data_dir()` as
`$HOME/Library/Application Support` (`platform/macos/os_macos.mm`), so an Apple runner was looking at a
directory that had never been written to. `tools/build_ios.sh` resolves the same two paths, accepts
`GODOT_EXPORT_TEMPLATES_DIR`, and prints the directory before exporting. That cause is inference from the
step names and the engine source, not a quotation from the log: the artifact from the next run is what
The next run's annotation is what will confirm or refute it. Verified locally that nothing regressed: `SKIP_CHECKS=1 tools/build_ios.sh` still
exports `build/ios/escape-tours.xcode.xcodeproj` (441 MB) and exits 0 on Linux, `bash -n` clean, the
workflow parses as YAML.

**The run after that fix (run 48360156420).** Same step, same failure. The per-OS templates directory was
therefore not the cause, or not the whole of it - which is exactly why the workflow stopped guessing at the
cause and started reporting the engine's own words. The other cheap candidate went in with it: when
`SKIP_CHECKS=1`, `tools/build_ios.sh` now runs `--headless --import` first, because `run_checks.sh` is the
thing that normally imports the project before an export packs it, and the iOS job skips it. Linux behaviour
is unchanged - the same 441 MB project, `bash -n` clean, the workflow parses as YAML with thirteen steps.
The next failure's annotation is the report; until it exists, the iOS compile is still unproven.

**The annotation reported (run 48363332531).** It read: `== import ==`, then `Killed: 9`, then
`== templates: /Users/runner/Library/Application Support/Godot/export_templates/4.6.3.stable ==`, then
`Killed: 9` again and `iOS export failed with exit code 137`. The templates were where macOS looks for them,
and neither Godot process printed a single line - the engine died at launch, which on Apple Silicon is what
an executable with a signature that does not validate gets instead of an error. The job had been running a
bare copy of `Godot.app/Contents/MacOS/Godot` taken out of the bundle, so the install step now keeps the
bundle, clears any quarantine attribute, signs it ad-hoc and probes it with `--headless --version` before
anything else is allowed to depend on it; a binary that will not run fails the install step rather than
mimicking a broken export three steps later. Both earlier guesses are retired as causes: the template path
was right, and the import pass never got to matter. `Xcode 16.4` on the runner is now on the record, which
is the fact the `macos-15` label exists to keep. The compile is still unproven; this run says whether that
was the last blocker.

**The compile reached the linker and stopped there (run 48366564232).** The signed bundle fixed the launch:
the export step ran the engine, wrote the 441 MB project, and the job failed further along, inside
`xcodebuild`, at exit 65. The annotation carried the linker's own words - every `libgodot.a` member ignored
because it is `x86_64` while `arm64` is required, then `Undefined symbols for architecture arm64: "_main"`.
That is an engine-template fact, not a project bug: Godot 4.6.3's simulator slice is called
`ios-arm64_x86_64-simulator` and its `libgodot.a` holds 2158 `*.x86_64.simulator.o` members and no arm64
ones, which I checked against the downloaded `ios.zip` and against this machine's export. So the script now
reads the archive instead of trusting the folder name and links for whichever architecture is really there,
with `IOS_ARCH` to override - on this template that means an x86_64 simulator app, which needs Rosetta on
an Apple Silicon Mac, while the arm64 device slice is the one the template supports natively. Verified
locally: `bash -n` clean, the same grep against the local export returns zero arm64 members, so the
derived choice is x86_64. This is the third consecutive run that has taught something rather than repeated
itself, and the second in a row where the annotation, not the guess, named the cause.

**The run that never reached a runner (run 48369004592).** Fifteen minutes in the queue, then a failure with
no steps, no log and no artifact: `The job was not acquired by Runner of type hosted even after multiple
attempts`, plus an `Internal server error` annotation, beside the standing notice that macOS arm64 runners
have capacity constraints. Nothing about the pipeline can be learned from that, and nothing about it can be
reported by the diagnostics steps, which only run inside a job that started. It is worth recording because
the previous four failures were all real signals and this one is not: the first thing to read on an iOS run
is whether the step list contains anything at all. Pushed again with the annotation now naming the
architecture the compile asked for, since that is the axis this job has been failing on.

**Two minutes later it reached a runner (run 48373108223).** The probe the annotation carries shows the
bundle installed correctly - `Format=app bundle with Mach-O universal (x86_64 arm64)`, `Signature=adhoc` -
the engine ran, the export wrote a 440 MB project, and the compile asked for `x86_64`, which is what the
template's archive holds. Xcode 16.4 refused the command itself: `destination implies architecture,
architecture must not also be specified`, exit 70. So `-destination` and `-arch` cannot both be given, and
the build is now named by `-sdk iphonesimulator -arch "$IOS_ARCH" ONLY_ACTIVE_ARCH=NO` instead. Five runs,
five different causes, four of them real: a retired runner label, a launch-time SIGKILL, an architecture
the folder name lied about, a flag conflict - and one run that never got a machine. The signature probe,
the export and the arch choice are now each independently reported, so the next failure can only come from
the link itself, and the annotation will carry the linker's words rather than my summary of them.

**Then the queue took over (runs 48369004592, 48374746021, 48379223761).** Three attempts waited fifteen
minutes each and failed with `The job was not acquired by Runner of type hosted even after multiple attempts`
and an `Internal server error`, beside the standing macOS arm64 capacity notice. No steps, no log, no
artifact: nothing about the pipeline is learnable from them, and the annotation step cannot report what never
started. I left that fact in the workflow's own comment rather than only in the docs, because the next person
to see an empty step list is reading the job definition and needs to know that the correct response is to
re-run it later instead of to change something - which is also why the retry is a `workflow_dispatch`, not
another push. So the honest state of the Apple half is: the engine runs on the runner, the export produces
the 440 MB project, the plist summary works, and the compile is unverified, because the fix to the
`-destination`/`-arch` conflict has not yet been given a machine. `tools/run_checks.sh` still ends `ALL
CHECKS PASSED` (352/192/17/310/9) here, so nothing else waits on Apple capacity.

**Put the evidence in the log, not just the reasoning.** The script's arch choice was derived from the
exported archive but only the conclusion was printed, so a failure would have carried `x86_64` without the
member count that produced it. `tools/build_ios.sh` now prints `== simulator archive: 2158
.x86_64.simulator.o ==` from the same single `strings` pass the decision comes from, and the failure
annotation greps that line out of the build log. Re-checked against this machine's export: 2158 members,
all x86_64, none arm64, and the detection returns x86_64; a missing archive prints the path it looked at
instead of an empty count.

