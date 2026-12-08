# Outstanding issues

Everything known to be unfinished, unproven or deliberately deferred, with the file to start from
and what would close it. Priorities:

- **blocker** - the app cannot be shipped to a phone without it.
- **group** - group play can misbehave or fail in a way a player would notice.
- **content** - story authoring or downloadable content is not trustworthy yet.
- **robustness** - it works today and will hurt later.

New entries: one per issue, keep the numbering, and link the ADR that explains the current behaviour.

This file is not a wish list. It tracks what is broken, unfinished or unproven in what already exists.
Ideas for things that do not exist yet live in `IDEAS.md` in the repo root, which the project owner
fills in when they want an idea worked through.

## Shipping blockers

### OI-01 - Android debug builds exist; a phone has never run one, and iOS does not

The `Android` preset exists and `tools/build_android.sh` produces `build/android-debug.apk`
(minSdk 24, targetSdk 34, package `app.escapetours`, versionCode 3 / versionName `0.2.2` from
`application/config/version`, OI-13), gated on `tools/run_checks.sh` and signed with the debug
keystore Godot generates; `apksigner verify --min-sdk-version 24` passes on v2+v3. It is a real
Gradle build now, and the script installs the Android build template when a tree does not have one -
that was the reason a headless export could not run at all on 2026-12-08 (see
docs/ops/running_locally.md). What remains is everything that needs hardware: no phone has run the
build, so "Android first" is still untested on a device, and iOS is still a plan (OI-04). The debug
APK also carries `tests/` and `tools/` (OI-18) and is not release-signed.

*Close it:* `adb install -r build/android-debug.apk` on a device and the OI-21 matrix, then an iOS
preset and a release signing path.

### OI-02 - real GPS has never been exercised

`AndroidSensorProvider` and `IosSensorProvider` look for a native singleton
(`GodotLocation`, `LocationPlugin`, `AndroidLocation`, `IOSLocation`) that no build in this repo
provides. `-- --real-sensors` on a laptop proves only that the app degrades honestly.

What has been closed since, and what it does not close: location gameplay is now playable and testable on
a PC. `-- --gps lat,lon[,accuracy]`, `-- --heading`, `-- --steps` and `-- --no-gps` (with their
`ESCAPE_TOURS_*` environment equivalents) seed the simulated provider, `GeoMath.destination_lat_lon()`
moves it in metres rather than degrees, `game/play/debug_panel.gd` walks it and stands it at the places
the loaded story names, and a failed reading now clears the cached position so a lost fix reaches the
gate. `tools/run_checks.sh` asserts all of it. None of that is a phone: it proves the gate maths, the
readouts and the fallback path, not a device's GPS.

*Close it:* a Gradle-build export plugin implementing the three methods listed in
`docs/sensors_and_permissions.md`, then a device test of the two behaviours that matter: a gate
reading a teleported position immediately, and `inside_radius()` widening by half the reported
accuracy. Until then no story claim about location gameplay is verified **on a phone**.

### OI-04 - iOS is a plan, not a path

`ios/plugins/` is empty and `IosSensorProvider` has never run. Steps (`ACTIVITY_RECOGNITION` on Android)
have no iOS equivalent documented. The export half has landed since: the `iOS` preset in
`export_presets.cfg` exports an Xcode project (bundle id `app.escapetours`, iOS 14 minimum, iPhone only,
team id a placeholder), its `Info.plist` carries the `NSLocationWhenInUseUsageDescription` and
`NSCameraUsageDescription` keys `PermissionFlow` declares - checked against it by
`tests/engine_checks.gd` - and `.github/workflows/ios.yml` compiles the exported project for the iOS
simulator, unsigned, on an Apple runner. No iOS build has ever run on a device.

*Close it:* the sensor decision - which sensors iOS will actually serve in v1, which is what
`ios/plugins/` and `IosSensorProvider` exist for - a real team id plus a build that boots on a phone, and
a `Capabilities` run on that phone.

## Group play

### OI-08 - the relay is plain `ws://` with a room code as its only gate

`Settings.relay_url()` accepts any `ws://` address and membership is proven only by knowing the
six-character code. Fine on a private LAN (how it is used today), not on the public internet.

The TLS transport half is now built and proven (`tests/tls_checks.gd`, run by `tools/run_checks.sh`):
`net/shared/tls_setup.gd` builds the `TLSOptions` both ends need, the relay serves `wss://` when
given `--tls-cert`/`--tls-key` (`TLS_CERT`/`TLS_KEY` for `tools/run_server.sh`) and refuses to start
on half a configuration rather than quietly serving plaintext, and a client verifying a `wss://`
server trusts a file (`--tls-trust` / `ESCAPE_TOURS_TLS_TRUST`), the system store, or the explicit
`--tls-insecure` / `ESCAPE_TOURS_TLS_INSECURE` escape hatch. The checks run against a real relay
child process and prove readiness by dialling through the production client (ADR-0019); a plain
`ws://` setup needs none of it. What is still open is the policy half: whether release builds default
to `wss://`, per-room tokens, and what changes when a relay is public.

*Close it:* `wss://` by default in a release build, a per-room token issued to the host, and a note
in `docs/ops/running_locally.md` about what changes when a relay is public.

### OI-10 - there is no hosted relay, and `services/` is empty

`services/local/` and `services/ops/` contain nothing, so "run the relay" means running it on your own
machine (`tools/run_server.sh`) and phones must reach it on the LAN.

*Close it:* `services/ops/` holding the deployment recipe (process, port, TLS, systemd or container)
and the limits that come with a shared server (`RelayGuard` constants, OI-08), or an explicit decision
to keep group play LAN-only for v1.

## Content and stories

### OI-16 - most puzzle types are on the list, none are built

`PuzzleRegistry.PLANNED` lists `choice`, `combination_lock`, `sequence`, `photo_task`,
`compass_bearing`, `tilt_find`, `walk_steps`, `timed_search` and `group_vote`; only `count_entry` and
`text_entry` exist. `photo_task` has never written to `user://photos/` (the permission UI it would need is built -
OI-03 closed - nothing declares a camera story for it yet); `group_vote` needs a relay round trip the protocol does not have - ADR-0015 gives the
room facts and one host cursor, and a vote is neither.

*Close it:* build them one at a time following `docs/puzzle_types.md`, each with a step in a story and
a case in `tests/ui_checks.gd`, which already builds every registered type from real story data.

### OI-27 - the `.pck` pack shape is never exercised

`Catalog` accepts `"pack": "pck"`, `StoryPack.load_pack()` moves a verified pack to
`user://stories/packs/` and mounts it, but no fixture `.pck` exists and no export preset can build one
(OI-01), so the one sentence in `docs/ops/running_locally.md` that tells an author how to publish art
and audio has never been followed. `tools/download_smoke.sh` proves the JSON half and the 404 half only.

*Close it:* decide whether story packs are exported by a Godot preset or by a packaging script, build
one fixture `.pck` under `tests/fixtures/remote/`, and add the install-and-play case to
`tests/download_checks.gd` (ADR-0014). That fixture is also what lets a pack be validated **before** it is
mounted - the half OI-28 could not close, because a mount cannot be undone in this engine build and a
pack that fails validation after mounting leaves `res://` showing its folder until restart.


## Robustness

### OI-18 - the checks ship inside the exported `.pck`

`tools/` and `tests/` live in `res://`, so a phone build carries the check scenes, the net probe and the
story lint. They are unreachable from the UI but reachable from the pack.

*Close it:* export presets (OI-01) that exclude `tests/`, `tools/` and `docs/`, plus a check that a
release pack contains no `res://tests/`.

### OI-20 - a crash still loses the last flush interval

`Log` now writes `user://logs/run-<n>.log` for the last `MAX_RUN_LOGS` (5) runs without being asked: on any
`Log.error()`, on pause and focus-out, on quit, and every `FLUSH_SECONDS` (20 s) while the ring buffer holds
something new. `user://logs/latest.log` stays the export a player sends, and *Save diagnostics* still writes
it.

What remains open is the trigger, not the file. This engine build gives GDScript no hook for an unhandled
script error (checked, not assumed - ADR-0013), so a hard crash is covered only by what was flushed in the
last `FLUSH_SECONDS`, and a crash that follows a warning rather than an error can lose the line that explains
it. Shortening the interval is a trade against writing a file on a phone, which is a number to measure rather
than to guess (the rule OI-26 closed with).

*Close it:* decide what a crash on a phone may cost, prove it by killing a device build mid-story - OI-21's
matrix is the place - and reading back the run log the crash left. If the answer is "less than 20 s of lines",
the interval changes with the measurement, and this entry records the measurement.

### OI-21 - lifecycle behaviour is untested where it matters

`main/lifecycle.gd` saves on pause, focus-out, pre-delete and quit, and `Router.finish_fading()` kills
pending tweens at exit. `tests/ui_checks.gd` proves the back path; nothing proves that a phone swiped
away mid-puzzle resumes where it stopped.

*Close it:* a device test matrix (pause, swipe away, incoming call, rotation) in `docs/ops/testing.md`,
run once OI-01 exists.


## Localisation, accessibility and polish

### OI-22 - the localisation check proves keys and placeholders, not correctness

`tests/l10n_checks.gd` proves every `tr()` key has an `en` and a `da` row, that both locales resolve, that
no row is empty, and that the placeholders a row asks for match the other language's in count and order -
the `"%s about %d steps"` against `"%d ... %s"` class of bug, which is a crash on a Danish phone rather
than a typo. What it still cannot prove is that the Danish wording is right, or that a longer translation
still fits a button.

*Close it:* a manual Danish read-through of every screen - the wording is currently written by the person
who wrote the code (ADR-0009) - plus the fit measurement OI-23 needs.

### OI-23 - one fixed text scale

`UiMetrics` fixes font sizes, button heights and margins for a 1080x1920 design with `canvas_items`
stretch. There is no accessibility font-scaling path, no contrast pass, and long Danish strings are
unproven on a small phone.

*Close it:* a text-scale setting that `UiStyle` respects, and a measurement that a heading plus a body
paragraph still fit the smallest supported viewport. `tests/ui_checks.gd` already builds every screen,
so it is the place to measure.

### OI-24 - the asset directories are empty on purpose

`assets/art`, `assets/audio`, `assets/fonts`, `assets/shaders`, `assets/animations` and
`assets/placeholders` hold nothing. `UiStyle` is code-only styling, so nothing has been tested against a
real font, real icons or a real audio bus. The full image shopping list - branding, backgrounds, button
icons, puzzle art, and the story-schema image fields that do not exist yet - is
`docs/design/graphics_needed.md`.

*Close it:* when the first art and audio pass lands, add its metrics to `UiMetrics` and re-measure the
screens (OI-23).

### OI-25 - the CI entry points exist but nothing calls them

`tools/run_checks.sh` and `tools/net_smoke.sh` are exit-code driven and time-boxed, and there is no
pipeline configuration in the repository. The repository itself now exists - `git init -b main` with a
baseline commit of the verified batch, so a change is a diff and a regression can be found with `git bisect`
- but it has no remote, so nothing runs the checks but whoever remembers to.

*Close it:* a pipeline that runs `tools/run_checks.sh` on every change and `tools/net_smoke.sh` on any
change under `net/`, with `$GODOT` pinned to the engine version the project is tested against
(ADR-0010, ADR-0013), and a remote the repository is pushed to so that pipeline has somewhere to run.

### OI-33 - the on-screen keyboard still covers the field on at least one phone

Three attempts, and measuring the screen is what found it. The v0.2.1 fix scrolled the focused field
above `DisplayServer.virtual_keyboard_get_height()`; on the phone this was reported from that height is
0 with the keyboard open and the window never resizes (Godot issue #66303: the Android path does not
honour the engine's own resize setting), so the scroll never ran. The v0.2.2 fix measured the window
shrink and otherwise assumed 420 design pixels - and the field stayed under the keyboard anyway, for
two reasons nothing in the code said out loud:

- **No headroom.** The relay field is the last editable row of the Settings column, and a
  `ScrollContainer` clamps `scroll_vertical` to `content height - container height`: scrolling can only
  ever bring the *end of the content* to the *bottom of the viewport*. Measured at a 1080x2400 viewport
  the settings column offered 552 px of lift, the relay field could not be raised above y=1930, and a
  1100 px keyboard needed it at y=1300 - 630 px of lift. No keyboard height, right or wrong, fixes that
  shape. `ScreenBase` now keeps a spacer under the column while a field is focused
  (`_set_keyboard_headroom`), sized like the keyboard, so the clamp always has more room than the field
  needs.
- **The wrong height, in the wrong units.** 420 was reasoned as "a quarter of a 1920-tall viewport", but
  `stretch/aspect=expand` makes a modern phone's viewport 2400 design px tall and its IME 40-45% of
  that; judged against 420 the overflow test found nothing to fix and did nothing at all. The fallback
  is `KEYBOARD_FALLBACK_FRACTION` (0.42 of the viewport actually in use), never below 420, and only on a
  platform that can have an IME (`OS.get_name()` Android/iOS) - desktop no longer scrolls for a keyboard
  that is not there. Reported and measured heights are converted device px -> design px, because
  `canvas_items` stretch scales by `min(window / base viewport)`: 1.0 on a 1080-wide phone, 1.33 on a
  1440-wide one.

`tests/ui_checks.gd::_check_keyboard_scrolls_the_focused_field_above_it()` is no longer allowed to use
the number the fix assumes - the v0.2.2 case asserted against its own assumption at a 1920x1920 headless
viewport where the two landed on the same pixel, so it could not have failed. It states the keyboard
height through `ScreenBase.forced_keyboard_height` (420 / 700 / 1000 / 1100 px), runs Settings at a
1080x2400 phone shape, and asserts too that a platform with no on-screen keyboard scrolls nothing.
Commenting the spacer back out makes 700, 1000 and 1100 fail with
`field bottom 1930 vs keyboard top 1400 (scroll 552)` - the shape of the original bug, now a red check.

*Still unproven:* 0.42 is a measurement of phone IMEs in general, not of *this* phone, and whether the
window-resize path ever fires on the failing device is still unobserved. The export with
`gradle_build/use_gradle_build=true` and `gradle_build/target_sdk=34` has been built since - the APK on
this machine is targetSdk 34 with `adjustResize` in its manifest - but the APK *on the phone* is the older
targetSdk 36 one, and it has to be replaced before that device says anything about this version (OI-01's
matrix). `tools/device_keyboard_check.sh` is how those numbers get read off the phone rather than argued
about: the viewport Godot scales into, the installed APK's `targetSdk`, and the IME height in design pixels.
This is deferred rather than blocked: the targetSdk 34 APK is built and sitting in `build/`, and the phone
left USB before `adb install` could run. On the next device it is three steps - `adb install -r
build/android-debug.apk`, focus the relay field in Settings, then `tools/device_keyboard_check.sh` - and
the number to compare against is 0.42 of the viewport, 1008 design px at 1080x2400.

## Closed recently, so the history is not lost

- Navigation had no real back stack (OI-05): `App.go()` always replaced the top of the stack, so back from
  any sub-screen landed on the menu (ADR-0006). `App.PUSH_FROM` now declares the forward transitions that
  form a hierarchy - menu -> browser/create/join/settings, browser -> play, create/join -> lobby, lobby ->
  play - and `App.go()` pushes a declared child, replaces the top for anything else, and replaces the whole
  stack for the menu, which stays the root that makes back a request to quit. Leaving a story is a pop like
  any other: `PlayScreen.on_back_request()` saves via `Session.leave_play()` and lets `App.handle_back()`
  unwind to the screen that opened the story, so back from play now lands on the browser or lobby the story
  was opened from instead of always the menu. `tests/ui_checks.gd::_check_navigation()` walks the hierarchy
  and asserts each press lands on its parent.

- A mounted story pack is provisional, and the app stops offering what it can no longer back (was OI-28):
  `StoryPack.record_mount()` is the mount half of `load_pack()` and refuses to remember a mount with no pack
  file behind it or no `story.json` in the folder it mounted; `StoryPack.is_mounted_usable()` is what every
  read of a mount now goes through; `Catalog.reap_gone_stories()` runs at the start of a listing and drops
  both a mount whose pack file is gone and an installed entry whose folder is gone - the second reported
  through `rejected_entries()`, so the story browser says why the story vanished. `story_dir_for()` answers
  `""` for a provisional mount rather than the `res://` folder it mounted, so `Session.load_story()` reports
  an unknown story instead of opening a folder that no longer has a story in it (ADR-0013, ADR-0014).
  `tests/engine_checks.gd::_check_provisional_packs()` proves both halves. What it does not do is unmount:
  `res://` still shows the mounted folder until the app restarts, and validating a pack *before* mounting it
  needs the fixture `.pck` OI-27 still has to get.


- A run leaves a witness whether or not anyone asked for one (the file half of OI-20): `Log.begin_run()` opens
  `user://logs/run-<n>.log` at boot and keeps the last `MAX_RUN_LOGS` (5) of them, dropping older ones;
  `flush_to_run_log()` runs every `FLUSH_SECONDS` (20 s) while the ring buffer holds something new, again on
  any `Log.error()`, and again on pause, focus-out and quit. `user://logs/latest.log` keeps its old job - the
  export a player sends - so the two files answer two questions. `tests/engine_checks.gd::_check_run_logs()`
  proves a line reaches the file without being asked for, that an error flushes itself, that the timer flushes
  on its own (with the interval shortened for the check rather than waited out), that only the last few runs
  survive, and that a new run never reuses a number. The trigger half - Godot offers no hook for an unhandled
  script error - stays open in OI-20.

- A save names the shape it is written in, and a shape this build cannot read is refused rather than
  overwritten (was OI-17): `SaveStore.SCHEMA_VERSION` is what a save declares, `migrate()` walks an older file
  up through the `_upgrade_to()` steps and fills what that file never wrote, and anything newer - or a field of
  the wrong kind, or a file naming a different story - is refused with a reason that says which of those it is.
  A refusal never deletes (ADR-0014), and this is where that rule earns its keep: `can_overwrite()` is what
  stops the automatic writes - pause, focus-out, quit, a solved step - from putting a step-one story over a
  file this build cannot read, and `Session.resume_saved()` reads the save before it starts anything, so a
  failed resume leaves no runtime that would save over it. The only way an unreadable save goes is the player
  pressing *Start again and discard the unreadable save* on the problem screen
  (`Session.discard_unreadable_save()`, which refuses when the save reads fine).
  `tests/engine_checks.gd::_check_save_shapes()` proves the migration, each refusal, the blocked overwrite and
  the file surviving both; `tests/ui_checks.gd::_check_an_unreadable_save_says_so()` walks the menu's Resume
  button, the screen's wording, and the discard starting the story at its first step. Group play did not read
  a save at the time (ADR-0017); OI-32 is what changed that, and it is the reason this was closed first.

- Whether rooms are persisted was decided rather than drifted into (was OI-09): ADR-0017 makes a room a live
  roster plus the latest cursor that dies with its members, the relay gains no file path, and a relay restart
  is recovered by the room *code* - the phone that started the room starts it again under a new code
  (`room_renewed` kind "recreated") while a member is told to ask whoever started it for that code. Persisting
  a cursor was worked through and deferred behind a relay that outlives its group (OI-10): a restored room
  needs a schema to migrate, a rule for what counts as stale, a `RoomCode.generate()` that knows restored
  codes so a new group cannot take one, a store path the checks can point elsewhere (the problem OI-19 was
  closed for), and a widening of what ADR-0001 lets the relay do. What the decision left behind - a group back
  at step one - was tracked as OI-32, which has since closed it: the phone that re-hosts a room seeds the new
  room from its own progress, so `recreated` no longer means the story starts again.

- A phone that loses its relay dials back instead of quitting (was OI-07): `ReconnectPolicy` owns the
  schedule - six retries at 1, 2, 4, 8, 16 and 16 s, 47 s in total, inside the relay's own 120 s room
  lifetime - `Net.keep_room_alive` is what separates "the player left" from "the connection died"
  (`Net.want_room()`, set when `SessionClient` asks for a room and cleared by `leave_room()`), and a dial
  that never completes counts as a loss after `Net.CONNECT_TIMEOUT_SECONDS` (8 s) instead of waiting
  politely. While a retry is pending the client emits `reconnecting` rather than `closed`, so the play
  screen's HUD and the lobby status line say "reconnecting, attempt 2 of 6" and a blip never sends a
  playing group to the problem screen. `SessionClient` remembers the room it wants (`wanted_room()`) and
  answers a successful dial with a `join_room` for that code - never a `create_room`, because starting a
  room is the one thing only its first phone may do - reporting what came of it as `room_renewed`:
  "rejoined" (the same room, the same code), "recreated" (the room was gone, so this phone started it
  again under a new code the group has to be told) or "gone" (this phone was a member and may not restart
  it). A member that comes back is put back on the step the group is on (`Session._sync_member_with_room`),
  because the room moved on while this phone was away. `tests/relay_checks.gd::_check_reconnect_policy()`
  proves the schedule, the give-up sentence and the leave-versus-loss difference;
  `tests/ui_checks.gd::_check_reconnecting_is_not_a_dead_end()` proves what the screens say and that a real
  give-up does reach the player; `tools/net_smoke.sh` scenario 2 drops a member's own socket inside a live
  room and asserts it lands back in the same code and keeps playing, and scenario 3 kills the relay under a
  playing host and asserts it notices, keeps dialling, asks for the code it remembered, takes the refusal,
  and hosts the same story again in a room a second phone joins (ADR-0016, ADR-0015).
- A group whose relay restarted keeps the step its host had reached (was OI-32): `recreated` no longer means
  the story starts again. `Session._resume_recreated_room()` seeds the new room from this phone's own progress,
  in that order - the runtime it is still standing on, when the relay went away and this phone did not;
  otherwise the save it wrote for that story, read through `SaveStore.read_save()`, which is the same shape and
  version check a resume from the menu goes through; and if there is neither, nothing at all, so a room that had
  not started yet keeps its lobby and its Start button and no line claims progress this phone does not have. The
  recovered cursor goes into `client.announce_started()` before this phone shows its story again, so the step
  comes back under ADR-0015's rule that the host's cursor is the room's truth: the room is told the story has
  already started, and a phone that joins a room that is already playing is put on that step by
  `Session._sync_member_with_room()`, which now runs for a fresh join as well as for a rejoin. A save this build
  cannot read is still a refusal rather than a restart: the host says so on the team feed
  (`NET_ROOM_RESUME_FAILED`) and does not announce a step it cannot back - OI-17's rule reached from the other
  side. `StoryRuntime.restore_state()` had to be told what it answers: `ok` now means "this state fits this
  story", not "the gate is satisfied here" - standing at a clue the group has not opened is where the player was,
  and refusing that would turn a resume into a refusal and let the next automatic save write a step-one story
  over the file. The sentence a player is left with names the live room code (`NET_ROOM_RESUMED`), because a
  screen keeps one feed line and this one arrives after "this phone started a new room: %s". Proved by
  `tools/net_smoke.sh` scenario 3 with `-- --drop-runtime` - the survivor walks to step `windows`, leaves play so
  that only the save is left, the relay is killed under it, re-hosts on `windows`, and the joiner, which knows
  nothing but the step written in `user://net_probe_step.txt`, has to land on `windows` too - and by
  `tests/ui_checks.gd::_check_a_recreated_room_keeps_its_step()` for the live-runtime, save-only and
  nothing-to-resume shapes. What it costs is written on ADR-0011 and ADR-0017: group play reads a save for the
  first time, and a group's continuity now sits on one phone's file.
- A permission is explained before this phone is asked for it (was OI-03, ADR-0018): `App._go_to_story()`
  decides which screen a started story gets - the play screen, unless the story's manifest needs a permission
  whose state is `UNDETERMINED`, in which case `ui/screens/permissions.gd` comes first, with each permission's
  name, what this phone has said about it, the sentence saying what it is for, and the button that asks
  (`Sensors.request_permission(capability)`). `PermissionFlow` stopped hiding that sentence in a
  `rationale_text_id` no code could resolve: `label_key` and `rationale_key` are `l10n/ui.csv` rows in en and
  da, and `tests/l10n_checks.gd` checks them by name because they are data rather than `tr()` calls a screen
  makes. A phone that already refused is not put back on the explanation at every story opening - the story
  opens and a clue gated on a place falls back to being confirmed out loud (ADR-0008) - and the way back is the
  permissions list in Settings, which names every permission this app declares and offers *Ask again* for the
  ones this phone has not answered or refused. `Sensors.dev_set_permission()` and
  `godot --headless --path . -- --unasked-permissions` put the simulated phone in the states a real phone sits
  in, which is what makes the flow lookable and assertable on a laptop:
  `tests/ui_checks.gd::_check_a_permission_is_explained_before_it_is_asked()` asserts the order (nothing had
  been asked of the phone by the time the screen appeared), what the screen says, that a refusal still plays a
  story, and that Settings re-asks and then stops offering. What a real OS answers, and how often it asks
  again, is still a device question (OI-02, OI-21).
- A phone that gave up on its room gets the room back as something to press (was OI-31):
  `Session.room_loss(kind)` names a room loss the way `Session._refusal` names a refusal - `ROOM_LOSS_RETRY`
  when this phone may press its own room again (the relay may still have it, or this phone is the one that
  started it) and `ROOM_LOSS_NEW_CODE` when the room is gone and only whoever started it may start it again -
  reading `SessionClient.wanted_room()`, which survives a give-up for exactly this reason. `App` reports a
  give-up with those details, and `ProblemScreen` puts the room action where the story reload used to stand:
  "Try room ABC-DE2 again" (`Session.retry_room()` over `SessionClient.retry_room()`, a `join` for the
  remembered code with a whole fresh retry budget and never a `create_room`, except for a host whose create
  never got a code back) or "Join a room with a code" for a member, which opens the join screen with the
  code field empty because this phone cannot invent the new one. A member whose room is gone is taken there
  by `room_renewed` kind "gone" instead of left on a lobby that will never fill, and the relay's own words
  ("no room with code ABC-DE2") stay on the copyable detail line. `tests/ui_checks.gd` proves both offers,
  where each one leads (`_check_a_gave_up_room_offers_a_way_back()`), and that a story refusal is not
  dressed up as a room problem; `tools/net_smoke.sh` scenario 2 presses the offer over a real socket and
  asserts the relay's answer leaves the phone in the room it was already in (ADR-0016, ADR-0017).
- A refusal now says what could fix it (was OI-30): `Session._refusal` names the kind -
  `REFUSAL_APP_VERSION`, `REFUSAL_DOWNLOAD` or `REFUSAL_CATALOG` - with the story id, `StoryLoader`
  carries `needs_app_version` from `StoryValidator` so nobody has to read a sentence to know which
  refusal it is, and `ProblemScreen` offers the one thing that helps: a Download button wired to
  `Catalog.download_story` (which re-opens the story when it lands), an "update the app" line naming
  this build, or "this relay's catalog does not carry it". A story that needs a newer app is never
  offered as a download, because that would only be refused again. Refusing members are visible in the
  room itself: `RoomSnapshot.note_refusal` marks them in the member list (cleared by their next fact),
  and the lobby shows it (`LOBBY_CANNOT_PLAY`). `tests/engine_checks.gd` proves the kinds against an
  installed story this app is too old for, `tests/download_checks.gd` proves the download kind against a
  real downloadable catalog entry, `tests/relay_checks.gd` proves the mark reaches every phone, and
  `tests/ui_checks.gd` proves what each screen offers (ADR-0014, ADR-0015).
- A room no longer depends on a host that has stopped answering (was OI-29): `Room` records when the
  host last moved the group and which member is waiting for it, `RoomManager::check_stalled_room()` hands
  the room to the member that has been asking for `HOST_RESPONSE_SECONDS` (15 s) without a cursor
  answering it, `RoomSnapshot.host_change_reason` carries *why* the host changed, and the app says it out
  loud (`GROUP_HOST_NOW`, `GROUP_HOST_NOW_YOU`, `GROUP_HOST_STALLED`) in the lobby status line and on the
  play screen's team feed (ADR-0015). A handover is not undone for `HANDOVER_COOLDOWN_SECONDS` (60 s), so
  a phone that comes back cannot win the role straight back. `tests/relay_checks.gd::_check_host_stall()`
  proves the request is held, that asking alone does not depose a host, that a cursor answers the request,
  that the promoted member can then move the group while the old host is refused, and that the room is not
  handed over twice; `tests/ui_checks.gd::_check_group_host_handover()` proves the sentences on both
  screens.
- Group progress no longer has a conflict, because it no longer has two writers (was OI-06): the host
  owns the cursor, members own facts, and `RoomManager` refuses a cursor from anybody else
  (ADR-0015). `tests/relay_checks.gd` proves a member's `step_advanced` and `game_started` are refused
  and change nothing, and `tools/net_smoke.sh` proves it over a real socket - the guest's cursor attempt
  comes back as "only the host moves the group", and the host's cursor arrives at the guest.
- App versions are compared now (was OI-13): `application/config/version` is the app's version
  (currently `0.2.0`), `AppVersion` compares it, `StoryValidator` refuses a story whose
  `min_app_version` is newer, `StoryLoader` carries the version through, `Catalog` refuses such an entry
  *before* downloading it, `tools/story_lint.gd` and `tools/schema_lint.gd` both check it, and the relay
  refuses a client that does not announce `NetMsg.GROUP_PROTOCOL` (ADR-0015).
- A room burst was measured instead of guessed at (was OI-26): a full room - 8 members, 7 solving the
  same clue in one window - costs 7 member facts and 7 host cursors of 568 bytes each, against a limit
  of 20 messages per 2 s per peer and 16 KiB per message. The host keeps 13 messages of headroom, so
  nothing is coalesced and no constant was raised; `tests/relay_checks.gd::_check_burst()` prints and
  asserts those numbers.
- The headless suites no longer write into a developer's profile (was OI-19): `tools/run_checks.sh` and
  `tools/net_smoke.sh` run with `XDG_DATA_HOME` pointed at a temp folder, like
  `tools/download_smoke.sh` already did, so saves, settings, installs and `user://net_probe_code.txt`
  from a CI run cannot appear in your own story store or menu.

- Downloading a story is now exercised end to end (was OI-11): `tools/download_smoke.sh` serves
  `tests/fixtures/remote/` with `python3 -m http.server` and runs `tests/download_checks.tscn` against
  it - 39 assertions covering a good pack installing and playing, a wrong digest, a missing digest, an
  id that is not a folder name, a file list that climbs out of the folder, a non-JSON file in a JSON
  pack, a 404 pack, and no scratch left behind (ADR-0014).
- A missing or wrong checksum is refused, not warned about (was OI-12): `Checksum.verify_download()`
  is the strict path used for anything fetched over HTTP, `Checksum.matches()` stays the lenient path
  for content that ships inside the app. A remote entry without `checksum_sha256` is refused before
  anything is downloaded, and the reason lands in `Catalog.rejected_entries()`.
- `content/schema/` holds a JSON Schema for `story.json`, `manifest.json` and `catalog.json` (was
  OI-14), and `tools/schema_lint.tscn` fails when a schema enum and the engine constant it copies stop
  agreeing - 84 checks, in `tools/run_checks.sh`.
- A sensor gate with no fallback is refused by `StoryValidator` itself, in CI and on the phone (was
  OI-15): `StoryConditions.SENSOR_RULES` names `inside_radius`, `steps_at_least` and `capability`, and
  `tests/engine_checks.gd` asserts each one both ways (ADR-0008). The duplicated rule that used to sit
  in `tools/story_lint.gd` is gone, so there is one owner of the rule.
- A story that will not play here is refused **before** it is installed, and the reason is shown where
  the player asked: `Session.load_story()` answers `refused: true`, `ScreenBase.report_load_failure()`
  puts it on the problem screen, and the story browser keeps `Refused: <id>: <reason>` on its status
  line (ADR-0009, ADR-0014).
- `DirAccess.remove_absolute()` does not delete a folder that has contents in this engine build, which
  left download scratch behind. `LocalStoryStore.remove_tree()` walks the tree instead, and
  `tools/download_smoke.sh` asserts nothing survives (ADR-0013).
- The hosting screen's Create button could not open a screen at all: `ui/screens/create_game.gd` called
  a global `left(raw, 24)`, which GDScript 4 does not have. Fixed with `substr()`, and
  `tests/ui_checks.gd` now presses that button in CI (ADR-0013).
- `count_entry`'s numeric-keyboard request used a ClassDB constant lookup this engine does not have; it
  is now a guarded lookup and cannot break the puzzle (ADR-0013).
- The play screen opened blank whenever the runtime had already announced the step - auto-play, a hosted
  room, a resumed save. It now paints from `Session.current_step_info()` (ADR-0005).
- Leaving a story took one accidental back press, and the on-screen Back button left immediately while
  the gesture asked first. Both now run through `App.handle_back()` and both need two presses, saving on
  the way out (ADR-0006). Verified on a phone 2026-12-04 via `adb input keyevent 4` and
  `dumpsys window` focus checks: press 1 arms ("Press back again to leave the story"), press 2 leaves
  the story and rewrites `saves/harbour_windows.json`, a third press from the menu exits the app.
- Screen fade tweens called back into freed nodes at quit. `Router` tracks its tweens and kills them in
  `finish_fading()`, and fade callbacks take an instance id (ADR-0005).
- `text_entry` rendered "turn left about 2%s" from a literal format string; the format is now a CSV row
  (ADR-0009).
- First Android device testing (2026-12) found two UI defects, both fixed in `ScreenBase`, the one
  skeleton every screen extends: (1) the soft keyboard covered the field being edited - Android draws
  the IME over the window instead of resizing it, so a focused `LineEdit` is now scrolled above
  `DisplayServer.virtual_keyboard_get_height()` while the keyboard is up; (2) screens had no background
  of their own, so with `Router` keeping the whole back stack in one container the screens below showed
  through and their buttons and fields overlapped - every screen now paints an opaque full-rect
  `UiStyle.BG` background. The debug panel's usability finding traced to (2) and is expected to improve
  with it; confirm on a device (OI-01 matrix).

