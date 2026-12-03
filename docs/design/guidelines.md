# Design guidelines

The rules this project follows. They exist because of mistakes that already happened, so each one
says what it prevents. If a change needs to break one, write an ADR (`docs/decisions/README.md`)
that says why - a guideline is not a law, it is the default someone else has to argue against.

## 1. Layers, and what may not touch what

| Directory | May depend on | Must never depend on |
| --- | --- | --- |
| `engine/story/` | `engine/`, `platform/geo/`, `engine/diagnostics/` | `ui/`, `net/`, autoloads other than `Log` |
| `engine/puzzles/` | `engine/story/` (`StoryStep`), `ui/theme/` | `net/`, `main/` |
| `platform/` | `engine/diagnostics/`, `content/targets/` data | `engine/story/`, `ui/`, `net/` |
| `net/shared/` | nothing app-specific | `engine/`, `ui/`, `main/` |
| `net/server/` | `net/shared/`, `engine/diagnostics/` | `engine/story/`, `ui/`, `platform/` |
| `net/client/` | `net/shared/`, `Settings`, `Log` | `ui/` |
| `ui/`, `game/` | `App`, `Session`, `Router`, `Settings`, read APIs in `engine/` | `net/client/` directly - go through `Session` |
| `main/` | everything (it is the wiring) | - |

- **Story JSON never contains a `res://` path.** It names a puzzle type and a target id
  (ADR-0003, ADR-0004).
- **Screens never call each other**, and never touch `Net` or `StoryLoader` directly. They ask `App`
  to navigate and read `Session` for state (ADR-0005, ADR-0006).
- **`net/server/` stays liftable**: if the relay needs a story concept, that concept belongs in
  `net/shared/` as data, not as an `engine/` import (ADR-0001). That is why the relay gates clients on
  the integer `group_protocol` they announce instead of comparing an app version: `AppVersion` lives in
  `engine/`, which `net/server/` may not import. Two small helpers either side of the line, each with
  its own test, is the cheaper trade (ADR-0015).
- **Only the host writes the group's cursor** (ADR-0015). A member publishes a fact about itself -
  `step_solved`, `step_failed`, `hint_used`, `fallback_confirmed`, `advance_requested`,
  `story_unavailable` - and never `progress` or `story_state`; `RoomManager` refuses a cursor
  (`game_started`, `step_advanced`) from any peer that is not the host. On the receiving side a fact may
  only reach `StoryRuntime.complete_step_from_group()` or `confirm_gate_from_group()` - never
  `advance()` or `submit_answer()`, which are the local, gate-checked paths.
- **A puzzle view never decides whether an answer is right.** `AnswerChecker` does (ADR-0004).

## 2. Naming and layout

- The directories are the vocabulary: a new screen goes in `ui/screens/`, a puzzle in
  `engine/puzzles/<type>/`, a provider in `platform/sensors/providers/`, a check in `tests/`.
- Files and functions are `snake_case`; `class_name` types are `PascalCase` (`ScreenBase`,
  `CheckReport`, `SensorProvider`); constants are `CONSTANT_CASE`.
- An autoload is named as it is in `project.godot`: `Log`, `Settings`, `Capabilities`, `Sensors`,
  `Net`, `Catalog`, `Session`, `Router`, `App`.
- Every file starts with `##` comments that explain why it exists, not what each line does. A
  non-obvious decision gets a comment at the decision site pointing at the ADR or the engine quirk
  (`net/client/net_client.gd` on peer ids, `main/router.gd` on tween callbacks).
- Prefer a named constant to a repeated literal: `MAX_NAME_LENGTH`, `MAX_DIGITS`,
  `PLAYER_NAME_MAX_LENGTH`, `READING_MAX_AGE_SECONDS`, `TRANSITION_SECONDS`.
- When pictures are needed create a placeholder png file and add to a outstanding issue for all placeholders needing replacement.
- Comments in `project.godot` start with `;`, not `#`. A `#` line is not a comment there, and it eats
  the setting next to it: `application/config/version` silently read back as an empty string until the
  comment was rewritten with `;`.

## 3. Strings

- Every UI string is `tr("ALL_CAPS_KEY")` **and** gets an `en` and a `da` row in `l10n/ui.csv` in the
  same change. `tests/l10n_checks.gd` fails the build otherwise (ADR-0009).
- Formatted strings keep the format in the CSV: `tr("PUZZLE_DIRECTION_STEPS") % [side, steps]`. A
  literal English sentence in code is a bug.
- Author the CSV and re-import (`tools/run_checks.sh`, or `godot --headless --path . --import`);
  never hand-edit `l10n/*.translation`.
- Story text is not UI text: a `text_id` into `content/stories/<id>/text/<locale>.json`, read through
  `Session.text()` so a missing id shows the key instead of an empty label.

## 4. Story data

- A new field in `story.json` means changing `StoryLoader`, `StoryStep` / `StoryChapter`,
  `StoryValidator`, `tools/story_lint.gd`, `content/schema/story.schema.json` and the bundled story
  **in one change**. A field the validator does not know is a field that ships unvalidated, and a
  schema the validator has outgrown fails `tools/schema_lint.tscn`.
- A new gate rule goes in `StoryConditions.KNOWN_RULES`, in `story.schema.json` and in its
  `x-escape-tours.require_rules` list. A new answer method goes in `AnswerChecker.METHODS` *and*
  `AnswerChecker.check()`. An unknown rule or method must fail with a reason, never pass silently.
- A new fallback mode goes in `StoryValidator` and `StoryRuntime` together, with a case in
  `tests/engine_checks.gd`. Today only `manual_confirm` exists.
- Gates reference a target id; coordinates live in `content/targets/real_world_targets.json`. Never
  inline lat/lon in a story.
- Every gate built on a rule a device may not be able to answer - `inside_radius`, `steps_at_least`,
  `capability`, listed in `StoryConditions.SENSOR_RULES` - needs a `fallback`, or `StoryValidator`
  refuses the story in CI and on the phone (ADR-0008, ADR-0014). A gate on `flags`, `items`,
  `time_of_day` or `always` needs none: a phone can always answer those.
- **`min_app_version` is a comparison, not a label.** It is checked against
  `application/config/version` by `AppVersion` in `StoryValidator` (so bundled, installed and downloaded
  stories all refuse the same way) and again in `Catalog._entry_problem()` before a byte is fetched
  (ADR-0015). Bump `application/config/version` in the same change that changes what the app understands
  about group play, and raise `RoomManager.MIN_GROUP_PROTOCOL` with it - a story or a client older than
  the handshake must get a sentence it can show, not a silent malfunction.

## 4b. Downloadable stories

- **A checksum or no download.** A remote entry publishes the sha256 of its own `story.json`;
  `Checksum.verify_download()` refuses anything missing, malformed or mismatched.
  `Checksum.matches()` stays the lenient path for content that ships inside the app (ADR-0014).
- **A story id is untrusted input.** It arrives from a catalog or a relay message and it becomes a
  folder name. Build paths only through `LocalStoryStore.installed_dir()`, `pack_path()` and
  `Catalog.scratch_dir_for()`, which answer `""` for an id that fails `STORY_ID_PATTERN`.
- **Never install from scratch, and never download into the install folder.** Downloads land in
  `user://tmp/`, are verified, then validated, then installed; a refusal clears the scratch tree
  (`LocalStoryStore.remove_tree()` - `DirAccess.remove_absolute()` does not delete a folder that has
  contents in this engine build, ADR-0013).
- **A files pack is JSON only.** Art and audio mean a `.pck`. A listed path may not be absolute and
  may not contain `..`.
- **A refusal never deletes.** Installed content stays until a person removes it; a refusal is a
  refusal to fetch, install or start.
- **A refusal is shown.** `Session.load_story()` answers `refused: true` with a sentence, screens
  route it with `ScreenBase.report_load_failure()`, the story browser keeps the reason on its status
  line, and `Catalog.rejected_entries()` records it for whoever published the catalog (ADR-0009).

## 5. Puzzles

- Register the type in `PuzzleRegistry.ENTRIES` with `label`, `scene`, `answer`, `input`. A type in
  `PLANNED` is a wish, not an interface.
- Extend `PuzzleBase`: override `_configure_step()` for the input widget and `read_answer()` for the
  answer shape. `answer_submitted` is the only exit; results are rendered through `show_feedback()`.
- Input limits come from the puzzle (`MAX_DIGITS`). An engine capability you are not certain exists
  is requested defensively (ADR-0013): `count_entry` asks for a numeric keyboard *if the engine can
  provide one* and plays correctly if it cannot.
- A puzzle type a story references but the app does not have must explain itself on screen
  (`PuzzleHost` fallback label) instead of showing an empty panel.

## 6. Navigation and screens

- Add a screen by adding a `State`, its path in `App.SCENES`, and a named `App` helper. Screens call
  helpers, never `Router` directly, and never another screen (ADR-0006).
- A screen builds itself in `build()` and reads `params`: `Router` calls `set_params()` before
  `add_child()` (ADR-0005).
- A screen that needs confirmation before leaving overrides `on_back_request()`. Do not special-case a
  state in `App` or `Router`. The gesture and the on-screen Back button both run through
  `App.handle_back()`, so a confirmation applies to both.
- Keep `application/quit_on_go_back=false`: `main/lifecycle.gd` is what saves progress before an exit,
  and `App.handle_back()` returning `false` at the menu is the only intended way to quit.
- A screen that opens *after* the runtime already announced the step (auto-play, a hosted room, a
  resumed save) paints itself from `Session.current_step_info()` rather than waiting for the next
  `step_changed` - that omission once produced a blank play screen.

## 7. Session and relay

- Anything a player does to a story is a `Session` method (`submit_answer`, `advance_narrative`,
  `retry_gate`, `confirm_presence`, `use_hint`) returning `{ok, reason, ...}`. Screens do not call the
  runtime or the relay directly.
- A new relay message type is a change in eight places, all of them: `NetMsg.TYPE_*`,
  `NetMsg.CLIENT_TYPES`, `NetMsg.RELAYED_TYPES`, `NetMsg.CURSOR_TYPES` **or** `NetMsg.FACT_TYPES`,
  `NetMsg.RELAY_PAYLOAD_KEYS`, a handler in `RoomManager`, a handler in `Session._on_story_event` - plus
  a case in `tests/relay_checks.gd`. A relayed type that lands in neither the cursor list nor the fact
  list fails `tests/relay_checks.gd` on purpose, because "which kind is it" is the question ADR-0015
  answers.
- **Never add a key that carries an answer.** `SENSITIVE_KEYS` is stripped at any depth before relaying,
  and a payload key is only relayed at all if it is listed in `RELAY_PAYLOAD_KEYS` (ADR-0002, ADR-0012).
  A fact payload carries no `story_state` at all, so there is nothing nested left to hide an answer in
  (ADR-0015).
- **A lost relay is dialled again, and the room is asked for by code** (ADR-0016). `ReconnectPolicy` owns
  the schedule and the give-up sentence; `Net.keep_room_alive` - set by `SessionClient` when it asks for a
  room and cleared by `leave_room()` - is the only thing that says whether a dropped socket is a recovery or
  a decision. Nothing may report a drop as lost while `Session.is_reconnecting()`: screens show
  `NET_RECONNECTING` and wait. Re-joining uses `join_room` with the remembered code; only the phone that
  started a room may start it again, and then `room_renewed` says so with the new code.
- **A room is not a durable object** (ADR-0017). `RoomSnapshot` is a live roster plus the latest cursor, and
  nothing in `net/server/` may write room state to disk. What survives a relay restart is the room *code* and
  the `recreated` path above: the phone that re-hosts seeds the new room from its own progress - the runtime it
  is standing in, or the save it wrote for that story - and announces that cursor instead of starting the story
  again (OI-32). The relay still stores nothing. Persisting room state on the relay is OI-10's decision to
  reopen, and it has to arrive with a `schema_version` to migrate, a rule for what counts as stale, a
  `RoomCode.generate()` that knows restored codes, and a store path the checks can point elsewhere - the problem
  OI-19 was closed for.
- Text that leaves a phone for a whole room is bounded where it is produced: `NetMsg.trim_reason()` makes
  a refusal reason one line of at most `MAX_REASON_LENGTH`, and `NetMsg.sanitize()` applies it again so
  one broken client cannot send its log to eight phones.
- The cursor is the host's whole state (`progress` + `story_state`); everything else is one member's
  fact, and only the host's cursor is expected to resync a late joiner or a drifted member. Respect the
  guard - 20 messages per 2 s per peer, 16 KiB per message, 8 members per room. Measured, not guessed:
  a full room solving one clue in the same window costs 7 member facts and 7 host cursors of about 570
  bytes (`tests/relay_checks.gd::_check_burst()`). If a change multiplies what the host publishes,
  coalesce it before raising a limit, and leave the measurement asserting.
- Member ids come from the relay (`you` in `room_state`), never from a client's transport id.
- **Who holds the room is the relay's decision, never a client's** (ADR-0015). `RoomManager` assigns the
  host on join, on disconnect (`Room._pick_host`) and when a member's `advance_requested` has waited
  `HOST_RESPONSE_SECONDS` without a cursor answering it; `RoomSnapshot.host_change_reason` says which of
  those happened, and a handover is not undone for `HANDOVER_COOLDOWN_SECONDS`. Fix a stalled host with
  a heartbeat in `Room`, never by letting a second peer write a cursor.
- **A refusal says what could fix it** (ADR-0014, OI-30). `Session._refusal` decides the kind -
  `REFUSAL_APP_VERSION`, `REFUSAL_DOWNLOAD`, `REFUSAL_CATALOG` - because it is the only place that knows
  what the validator refused over and what the catalog could supply. Screens act on the kind and never
  guess from the wording of a reason; a story that needs a newer app is never offered as a download.
- **A lost room says what this phone may press** (ADR-0016, OI-31). `Session.room_loss(kind)` names the
  kind - `ROOM_LOSS_RETRY` for a phone that may ask that room again (the relay may still have it, or this
  phone is the one that started it) and `ROOM_LOSS_NEW_CODE` for one that may not start it - and
  `ProblemScreen` offers the room or the join screen where the story reload used to stand. A member is
  never offered a `create_room`: a second phone inventing a room splits the group in two.
- What the room has to keep visible lives in `RoomSnapshot`, not in a feed line: `host_change_reason`,
  and `refused` on a member that said it cannot play the story (cleared by its next fact). Both are facts
  the room already heard, so they travel in `room_state` instead of becoming new message types.

## 8. Sensors and permissions

- Ask a capability question (`inside_radius("custom_house", 60)`), never a GPS question. Story JSON,
  puzzles and screens must not contain lat/lon (ADR-0007).
- A provider that cannot answer returns `{"ok": false, "reason": ...}`. Inventing a reading is worse
  than refusing, because a wrong position breaks a clue silently.
- Anything that blocks progress on an unmeasurable sensor must have an authored `fallback`
  (ADR-0008), and the gate must stay closed - not pass - when the group simply is not there yet.
- Dev aids return `false` when the mock provider is not answering GPS. Assert that return value in
  any test that uses them.
- A dev aid is built only when `DevConfig.is_enabled()`, and it moves the simulated provider rather than
  inventing a reading for a device that is answering for itself: `game/play/debug_panel.gd` and
  `-- --gps` are that rule written down. It takes its places from the loaded story
  (`Story.target_ids()`), never from coordinates it keeps by hand - the same rule story JSON follows
  (ADR-0007).
- A failed reading clears the cached one. A gate that cannot be measured reports `available: false` and
  lands in a step's `unavailable` list, which is what an authored `fallback` exists for; a stale position
  is an invented one.
- **A permission is explained before it is asked for** (ADR-0018). A story whose manifest needs a permission
  this phone has never been asked about gets `ui/screens/permissions.gd` before its play screen, and only that
  screen or the permissions list in Settings may call `Sensors.request_permission()`. A permission this phone
  refused does not interrupt play again: the gate falls back to what the author wrote (ADR-0008). A rationale
  is an `l10n/ui.csv` row - `label_key` and `rationale_key` - because the app is explaining its own request,
  not the story.
- A new permission means updating `Permissions` (capability, Android manifest, iOS plist,
  `label_key`, `rationale_key`) and `docs/sensors_and_permissions.md` in the same change.

## 9. Failing well

- A function that can fail returns `{ok, reason}` - no nulls a caller has to guess about, and never a
  silent pass. An unsupported `verify` method is a failure with a reason, not a free solve.
- Log through `Log` with a source tag (`Log.warn(text, "Router")`). What a player can be told goes on
  the screen; what a developer needs goes in the ring buffer, in `user://logs/latest.log` when somebody
  asks for it, and in `user://logs/run-<n>.log` whether or not anyone does - the run that crashes is the
  run that cannot ask (OI-20). An error is written to that file on the spot; anything else waits at most
  `FLUSH_SECONDS`.
- A screen load failure, a story that will not validate and a lost relay connection all end on the
  problem screen with the reason in it, because on a phone the problem screen is the only witness.
- A story the app refuses to load carries `refused: true` and a sentence in its `{ok, reason}` result;
  a screen routes it with `ScreenBase.report_load_failure()` instead of writing feedback that fades
  after six seconds. A misuse case (no story id, relay not connected) stays inline on that screen.
- A file on disk that this build cannot read is refused with a reason and never replaced by a write the
  app took on its own. A save is the case that hurts: a pause, a focus loss, a quit and a solved step all
  write one, so `SaveStore.can_overwrite()` is what stands between those and a file this build cannot
  read, and a resume reads the save before it starts anything so it cannot leave a step-one runtime that
  would save over it. Removing such a file is a player's decision, on a screen, never a fallback a
  function takes (ADR-0011, ADR-0014). The same rule holds when a save resumes a *room*: the host says it
  cannot resume rather than announcing a step it cannot back, and a fresh start is something the player
  presses (OI-32).
- Never let a check pass by weakening the check. If an assertion is wrong, fix the code or write down
  in `docs/design/outstanding_issues.md` why the expectation changed.


## 10. GDScript, and the engine version it runs on

The full reasoning is ADR-0013; these are the rules to write by.

- `substr(0, n)`, not `left()` / `right()`. Name the limit.
- Engine constants you are unsure of are looked up defensively:
  `ClassDB.class_has_integer_constant()` before `class_get_integer_constant()`, behind a helper, and
  the feature stays optional.
- Never pass a `Node` into a deferred callback - bind `get_instance_id()` and look it up again
  (`Router._finish_screen()`). Kill tweens before freeing what they animate (`Router.finish_fading()`).
- A successful `ResourceLoader.load()` is not proof a script compiled: a script with parse errors still
  loads as a `GDScript` resource. The tell is `script.can_instantiate()`.
- Type everything the project already types: typed variables, `Array[Dictionary]`,
  `PackedStringArray`, `for entry: Dictionary in`, explicit `match` arms. `CheckReport` and the
  `{ok, reason}` dictionaries are the house shape - do not invent a new one per file.
- Unsure about an API? `godot --headless --path . --dump-extension-api` and grep
  `extension_api.json`. Delete any probe script or probe scene afterwards: the compile sweep compiles
  everything under `res://`.
- Two engine quirks this project now codes around (ADR-0013): `DirAccess.remove_absolute()` does not
  delete a folder that still has contents (`LocalStoryStore.remove_tree()` walks it), and
  `godot ... --user-data-dir <path>` swallows the scene argument in this build, so
  `tools/download_smoke.sh` isolates `user://` with `XDG_DATA_HOME` instead.

## 11. Screens on a phone

- Sizes come from `UiMetrics`, colours and widgets from `UiStyle`. A hard-coded `Vector2(240, 60)` in a
  screen is a bug waiting for the next device.
- `SafeArea.apply()` runs once on the `Screens` container in `main/main.gd` and again in
  `ScreenBase._ready()` for the margins - a screen does not compute its own notch insets.
- Screen content goes in a `ScrollContainer` (that is `ScreenBase`'s column): long Danish text and a
  six-character code have to fit a small phone.
- Respect `Settings.motion_effects`: `Router` checks it for fades, and anything new that animates is
  optional in the same way.
- Buttons are built by `UiStyle.button()` / `quiet_button()` so touch targets stay at
  `BUTTON_HEIGHT`. A `Button` created bare is the start of an inconsistent screen.

## 12. Tests

Extend the check that already owns the area:

| You changed | Run, and extend |
| --- | --- |
| `engine/story/`, `engine/progression/`, `platform/geo/` | `tests/engine_checks.tscn` |
| `story_store/` (catalog, checksums, installs, downloads) | `tests/engine_checks.tscn` **and** `tools/download_smoke.sh` |
| `content/schema/`, a validator enum or a `StoryConditions` rule | `tools/schema_lint.tscn` |
| `engine/version.gd`, a story's `min_app_version`, `application/config/version` or `NetMsg.GROUP_PROTOCOL` | `tools/{story,schema}_lint.tscn`, `tests/engine_checks.tscn` **and** `tools/net_smoke.sh` |
| `net/` (any of `shared`, `client`, `server`) | `tests/relay_checks.tscn` **and** `tools/net_smoke.sh` |
| a screen, `App`, `Router`, `Session`, a puzzle | `tests/ui_checks.tscn` |
| `l10n/ui.csv` or any `tr()` string | `tests/l10n_checks.tscn` |
| a story's JSON or text | `tools/story_lint.tscn` |
| boot, lifecycle, dev flags, auto-play | the headless one-shot in `docs/ops/testing.md` §3 |

- `tools/run_checks.sh` is the pre-push gate and is time-boxed (`CHECK_TIMEOUT`, default 300): a check
  scene whose script failed to load makes Godot idle rather than fail (ADR-0010).
- Triage in this order: parse and load errors, then unknown class names, then failed assertions - a
  check that cannot load hides the failure underneath it.
- A check that cannot run is a failure, not a skip: assert, or make the check say why it cannot.
- Never weaken an assertion to make the suite green. Change the code, or record the changed expectation
  in `docs/design/outstanding_issues.md`.

## 13. Docs

- A decision that changes how something is *built* gets an ADR under `docs/decisions/`, under a page,
  with a `When to revisit` section. Naming and formatting changes do not need one.
- Anything unfinished, unproven or deferred gets an entry in `docs/design/outstanding_issues.md` with
  what would close it. Fixing it means deleting the entry, not marking it done.
- A rule you had to follow twice belongs here, in `docs/design/guidelines.md`, with the mistake it
  prevents.
- `docs/ops/testing.md` shows the *expected* output of the suites, including check counts: update it
  when a suite changes, and update `docs/ops/running_locally.md` when a command or a `user://` path
  changes.
- A code comment that explains a non-obvious decision points at the ADR or the engine quirk it is about.
- `IDEAS.md` in the repo root is the list of ideas to work through. The project owner fills it when
  they want an idea recorded; do not add entries to it unprompted, and do not reformat what is there.
- The three lists have different jobs: `IDEAS.md` is what we might build, `outstanding_issues.md` is
  what is broken or unproven in what we built, and `decisions/` is what we already chose. An idea
  becomes an ADR the moment it changes how something is built, and an OI entry the moment it turns out
  to be a defect.

## 14. Before you push

1. `tools/run_checks.sh` green, with no new `SCRIPT ERROR` or `Parse Error` in its output.
2. `tools/net_smoke.sh` green if anything in `net/` moved.
3. `tools/download_smoke.sh` green if anything in `story_store/` moved, or a story pack fixture changed.
4. `godot --headless --path . --quit-after 900 -- --auto-play harbour_windows --auto-quit` exits 0 if
   anything in `main/`, `ui/` or `game/` moved.
5. New UI strings have `en` **and** `da` rows, and the CSV was re-imported.
6. New story JSON is linted by a bundled story, not only by a hand-written check, and a new rule,
   kind, method or pack type also landed in `content/schema/` (`tools/schema_lint.tscn` fails if not).
7. No probe or scratch file left in `res://` - the compile sweep will compile it.
8. ADR, outstanding issues and `docs/ops/testing.md` updated to match what the code now does.

