# Testing the app

Four levels, cheapest first. Run 1 before you push; use 2-4 while you work.

## 1. Headless checks (everything that can fail without a human)

```bash
tools/run_checks.sh
GODOT=/path/to/godot tools/run_checks.sh      # both scripts honour $GODOT
```

The run gets its own `user://`: the script points `XDG_DATA_HOME` at a temp folder and deletes it, so a
check can never leave a save, a setting or an installed story in your own profile (the same trick
`tools/download_smoke.sh` already used).

Expected output today:

```
LINT OK                                   every bundled story loads, validates,
                                          resolves text ids and puzzle types, for this app version
SCHEMA LINT OK (84 checks)                content/schema/*.schema.json still says what
                                          StoryValidator, StoryConditions, AnswerChecker,
                                          PuzzleRegistry, Catalog, LocalStoryStore and AppVersion do,
                                          and the fixtures prove both
PASS  [engine] 352 checks                 geo math and its inverse, targets, every answer
                                          method, story loading in en+da, a full playthrough,
                                          a blocked gate plus its fallback, save/resume, the
                                          save shape - migration, refusal of a newer or broken
                                          file, and a file that an automatic write may not
                                          overwrite - join codes, the sensor-gate rule, the
                                          debug sensor inputs a PC run is played with,
                                          checksums, story ids, unsafe paths, installs and
                                          refusals, a mounted story pack whose file went away
                                          mid-session, app versions and what each refusal
                                          offers instead, group facts applied to a runtime,
                                          the export presets' declarations - every permission
                                          `PermissionFlow` names is in the Android manifest and
                                          every iOS Info.plist usage description is in the iOS
                                          preset - and the rolling run log a crash still leaves
                                          behind
PASS  [relay] 192 checks                  room lifecycle, host handover, late joiners,
                                          rate limits, answers never relayed, cursor ownership
                                          (a member cannot move the group), the group-protocol
                                          handshake, a host that stops answering a request losing
                                          the room, who in the room cannot play the story, the
                                          reconnect schedule a dropped phone follows, and a
                                          measured full-room burst
PASS  [ui] 310 checks                     every script compiles, every screen builds,
                                          the Create button works, puzzles answer correctly,
                                          a member who cannot play the host's story ends on
                                          the problem screen with the reason and an offer, a
                                          save this build cannot read says so on the problem
                                          screen and is only removed by the button that
                                          discards it, a room that had to be started again
                                          goes back to the step its phone had reached - from
                                          the runtime it is standing on, from the save on
                                          disk, or honestly saying there was nothing to
                                          resume - a permission this phone has never been
                                          asked for is explained before anything asks, a
                                          refused permission still plays the story and is
                                          found again in Settings, a handover says who moves
                                          the group, a phone that is dialling its relay back
                                          says so on the screen it is already on, a phone that
                                          gave up on a room is offered that room or the join
                                          screen, and the play screen's debug sensor panel
                                          moves the position a gate measures without leaving
                                          the story, and a field being edited is lifted clear of
                                          an on-screen keyboard stated at 420, 700, 1000 and 1100
                                          px on a phone-shaped viewport - while a platform with
                                          no keyboard scrolls nothing at all
PASS  [l10n] 9 checks                     CSV imported, en+da resolve, every tr() key has a
                                          row in both languages, no row is empty, a
                                          formatted string asks for the same placeholders in
                                          both languages, in the same order
ALL CHECKS PASSED
```

Run one area while working on it:

```bash
godot --headless --path . res://tests/engine_checks.tscn
godot --headless --path . res://tests/relay_checks.tscn
godot --headless --path . res://tests/ui_checks.tscn
godot --headless --path . res://tests/l10n_checks.tscn
godot --headless --path . res://tools/story_lint.tscn
godot --headless --path . res://tools/schema_lint.tscn
```

`tests/ui_checks.tscn` is the one that catches a broken screen: it loads every `.gd` in the
project (a script that fails to parse still loads as a resource, but cannot be instantiated -
that is the tell), then walks the app the way a player does - menu, browser, settings, back,
create, join, lobby, play, complete, problem - presses the Create button on the hosting screen, and
presses the play screen's Back button, which must need the same two presses as the back gesture.
`tools/run_checks.sh` time-boxes every scene, because a check scene whose own script fails to load
leaves Godot idling instead of failing.

Triage in this order: script parse/load errors, then unknown class names, then failed assertions -
a check that cannot even load hides the real failure behind it.

## 2. Play a story by hand (editor)

```bash
godot --path .            # or F5 in the editor
```

The main menu's *Device status* block is the first thing to read: what this build can sense
(`Capabilities.describe()`), which provider answers each capability (`Sensors.summary()`), the relay
address in use, and a warning that sensors are simulated.

Full manual pass through the bundled story (`harbour_windows`):

1. *Play a story* -> *Harbour Windows* -> the brief step. *Continue* advances narrative steps.
2. The `walk_over` step gates on being within 60 m of `custom_house`. The simulated phone starts next to
   that place, so open *Sensor debug* and step it away - select *1 km* and press *North* twice. The gate
   stays closed, the group is refused, and the screen says the distance. That is the "group is not there
   yet" state, and it must stay closed rather than pass.
3. Walk it back: press *South* until the distance the panel reports falls under 60 m, or press *Stand at
   Custom House* - the gate re-measures and opens. Both are the same aid as the menu's
   *Developer tools -> Teleport to the first clue*, which is the one to use when the story has already
   been left; the play screen's panel is the one that keeps you standing on the step while you do it.
   The arrow keys walk the simulated phone while the panel is open.
4. `windows` asks for a number: submit `9` (the step's `verify.expected`). Submit something wrong
   first - a wrong answer must show feedback and keep the step open (`max_tries` is 8).
5. `code_word` asks for a word: submit `lygten`. Wrong spellings must be rejected.
6. The complete screen appears and the save is written. Quit and relaunch: *Resume* returns to the
   saved position (`user://saves/harbour_windows.json`).
7. Delete that file (Linux: `~/.local/share/godot/app_userdata/escape-tours/saves/`) to replay from
   the start. Break it instead - put text that is not JSON in it - and *Resume* must refuse: the problem
   screen names the file, offers no story reload because a reload cannot fix a save, leaves the file alone,
   and the only thing that clears it is *Start again and discard the unreadable save*, which starts the
   story at its first step (OI-17).
8. Leaving a story: back during play takes two presses - the first shows *Press back again to leave
   the story*, the second returns to the menu with the run saved. Back on any other screen goes to
   the menu; back on the menu quits the app (that is what `quit_on_go_back=false` plus
   `App.handle_back()` is for). The play screen has no Leave button, so back is the way out.

To test an authored fallback: reach a gated step and tick *Simulate no GPS fix* in the debug panel (or
start the run with `-- --no-gps`). The gate becomes unmeasurable rather than merely closed, the step says
so, and *We are here* appears - it only appears when the step has a `fallback` block, and a step without
one must have no way past. Turning the fix back on re-measures the same gate.

## 3. Headless one-shot smoke test

```bash
godot --headless --path . --quit-after 900 -- --auto-play harbour_windows --auto-quit
```

Exit 0 with no `SCRIPT ERROR` / `Parse Error` means boot -> router -> story load -> first step
render -> save -> quit all worked. `--auto-quit` also writes `user://logs/latest.log`.

```bash
godot --headless --path . --quit-after 900 -- --auto-play harbour_windows --auto-quit 2>&1 \
  | grep -iE 'SCRIPT ERROR|Parse Error'      # no output = clean
```

### Downloading a story pack (automated, needs a web server)

```bash
tools/download_smoke.sh
PORT=8091 tools/download_smoke.sh
```

Starts `python3 -m http.server` over `tests/fixtures/remote/` - a hosted catalog plus loose JSON story
packs, which is exactly what an author without Godot would publish - and runs
`res://tests/download_checks.tscn` against it with `-- --catalog http://127.0.0.1:<port>/catalog.json`.
41 assertions, in the order the trust rule happens:

- the catalog is fetched, the bundled story is still listed, the good remote entry is downloadable, and a
  catalog story this phone does not have is refused as the kind of refusal that offers to fetch it;
- an id that is not a folder name, an entry with no published checksum, a file list containing `..`,
  and a non-JSON file in a JSON pack are each refused, with the reason in `Catalog.rejected_entries()`,
  and none of them is offered for download;
- a wrong published checksum refuses the download, installs nothing, and reports `checksum mismatch`;
- the good pack installs into `user://stories/`, is listed as installed, loads, and its text and its
  authored fallback arrive with it;
- a pack whose story has a sensor gate and no fallback is refused *before* it is installed, and the
  reason names the rule (`capability`) and the missing fallback - the sentence the player sees;
- a `.pck` that is not there fails with the http status, and no half-fetched pack is left behind;
- `Session.load_story("../evil")` is marked `refused: true` with a non-empty reason, which is what the
  problem screen shows;
- no download scratch survives the run (the fetched catalog itself is kept on purpose).

`user://` for the run lives under a temp folder (`XDG_DATA_HOME`), so a check never installs a story
into a developer's profile. The published digests in `tests/fixtures/remote/catalog.json` are verified
first; edit a fixture file and re-publish them with `tools/fixture_checksums.sh`, which leaves the one
entry whose digest is deliberately wrong alone.

## 4. Group play

### Automated (no UI, proves the wire path)

```bash
tools/net_smoke.sh
PORT=9411 tools/net_smoke.sh
```

Starts a real relay process and runs client probes over WebSockets (`tools/net_probe.tscn`), in three
scenarios, each against a relay of its own:

1. **`--role host` + `--role guest`** - the ADR-0015 round trip on a socket rather than in a simulated
   relay: the guest joins, the host announces the start, the **guest is refused** when it publishes a
   cursor ("only the host moves the group"), the guest's `advance_requested` reaches the host, and the
   host's `step_advanced` - a whole cursor - comes back to the guest.
2. **`--role host` + `--role blip`** - the common accident (ADR-0016): the blip drops **its own socket**
   while the room keeps playing, and must notice, dial back, ask for the room by the code it remembers,
   land on the step the group is on, and be the one that asks the host to continue. Nothing about the
   relay changes here; only the phone does.
3. **`--role survivor` + `--role joiner`** - the dramatic one: the script **kills the relay** under a host
   that is mid-story and starts a fresh one on the same port. The survivor must notice the loss, keep dialling
   (its first retry lands while the relay is still down), ask for the code it remembers, take the refusal,
   start the same story again under a new code **on the step it had reached**, and be joined by the joiner that
   reads that new code and has to land on the same step. The survivor runs with `-- --drop-runtime`, so the
   runtime is gone before the relay is and the only thing left to resume a room from is the save it wrote -
   the case a phone that restarted has. The step it reached travels between the probes in
   `user://net_probe_step.txt`, so the joiner's landing is compared against the survivor's own progress rather
   than against a number written in the script (ADR-0017's amendment, OI-32).

It fails if any of that is missing. Probes and relays run against a temp `user://` (`XDG_DATA_HOME`), so
the join code one probe writes for another never lands in your own profile. Logs are printed at the end and
kept in a temp directory on failure.

### Two windows on one machine (the fastest way to feel it as a player)

```bash
tools/run_server.sh                     # terminal 1: ws://0.0.0.0:9000
godot --path . -- --name Ana            # terminal 2
godot --path . -- --name Bo             # terminal 3
```

In window 2: *Create game* -> pick a story -> the lobby shows the six-character code and one member.
In window 3: *Join game* -> type that code -> the lobby on **both** sides now shows two members.
The host starts; both windows land on the play screen. What each one sends is different now
(ADR-0015): a phone that solves a clue publishes the fact, every phone applies that fact to its own
runtime, and only the host publishes the cursor - so both windows agree on one step rather than on
whichever phone published last. Press *Continue* on the member window: its own card advances at once
and the host is asked to move the group; press it on the host window and the cursor goes out to the
room. A member that cannot load the story the host started gets the reason on its own problem screen,
and the host sees the refusal in its team feed and in its member list, where that member stays marked
until it publishes something else.

The refusal is not the end of it: the member's problem screen offers what could fix it - a Download
button when this relay's catalog can supply the story, an "update the app" line when the story needs a
newer build than `application/config/version`, or "this relay's catalog does not carry it" when neither
applies (ADR-0014).

Now leave window 2 alone while you press *Continue* on window 3 a few times. After 15 s the room hands
the role to window 3 - both windows say who moves the group now, window 3's next press moves everyone,
and window 2 is refused with "only the host moves the group" if it tries to publish afterwards. That is
the other failure mode a real walk produces: a host that keeps its connection and stops answering
(`tests/relay_checks.gd::_check_host_stall()`).

Then close window 2 mid-story: window 3 must keep working and become host - the relay hands the room
over, and it has been applying the same facts so its runtime is already live. That is the failure mode
a real walk produces, and it is covered headlessly too (`tests/relay_checks.gd`). So is the subtler one:
a host that keeps its connection but stops answering. Press *Continue* on the member window and leave
the host window alone for 15 s, and the room hands the role to the member that asked - both windows say
who now moves the group, and the old host is refused if it tries to publish afterwards
(`tests/relay_checks.gd::_check_host_stall()`).

Both windows share one `user://` directory, so saves and settings are shared: good enough to test
group play, but expect *Resume* to reflect whichever window saved last.

Now restart the relay mid-story: Ctrl+C in terminal 1, then `tools/run_server.sh` again. Both windows say
"reconnecting to the relay, attempt 1 of 6" on the screen they are already on - neither is sent to a
problem screen for a few seconds of silence - and both dial back within the schedule. The room the relay
held died with it, which is the decided behaviour rather than a defect (ADR-0017), so the window that started
the room says so on its feed, starts the same story again under a new code **on the step it had reached**, and
shows that code in its feed - "Room ZZZ-333 continues where this phone left it: 2 of 5 steps done"; the member
window is told the room is gone and is taken to the join screen, where the new code it has been given can be
typed in (OI-31), and the member that types it in walks straight onto the step the group is on rather than back
to the beginning (OI-32). A window that gave up
on dialling at all gets the same choice on the problem screen - *Try room ABC-DE2 again*, or *Join a room with a
code* - instead of a Retry that only reloads the story. Scenario 3 of
`tools/net_smoke.sh` is this accident with the relay, and scenario 2 is the ordinary one: a phone that
drops its own socket inside a room the relay is still hosting, has to land back in the same code on
the step the group is on, and presses the room offer without being moved out of the room (ADR-0016).

### A phone and a laptop

```bash
ip -4 addr show scope global | grep inet      # e.g. 192.168.1.20
tools/run_server.sh                           # listens on 0.0.0.0:9000
```

On the phone (a dev build): *Settings -> Developer -> Relay address* -> `ws://192.168.1.20:9000`.
A **release** build ignores that stored value by design - there it is `--server`, the
`ESCAPE_TOURS_SERVER` environment variable, or the compiled-in default.

Checklist: same Wi-Fi network, no AP isolation, port not blocked by a firewall, relay started before
the app connects. On the phone you should see the relay address in *Device status*, lobby membership
updating live, and story progress staying in sync.
## 5. Sensors

Simulated sensors are on by default (`use_mock_sensors`), which is what makes sections 2-4 possible
on a laptop. Four ways to control the simulated phone, in the order they are read:

- Command line and environment, honoured only while developer tools are on:
  `-- --gps 55.69065,12.57221,40 --heading 90 --steps 1200 --no-gps --unasked-permissions`, or `ESCAPE_TOURS_GPS`,
  `ESCAPE_TOURS_HEADING`, `ESCAPE_TOURS_STEPS`, `ESCAPE_TOURS_NO_GPS`. `--unasked-permissions` is the same kind of
  aid on the other side of a sensor: it puts every permission this app declares back to *not asked yet* on the
  simulated phone, which is the state that makes the explanation screen appear before a story (OI-03). A coordinate that is malformed or
  out of range is refused with a reason rather than moved somewhere plausible.
- `user://dev_sensors.json`, read once at startup:
  `{"latitude": 55.6917, "longitude": 12.5683, "accuracy_m": 8.0, "heading": 90.0, "steps": 1200}`.
  The panel's *Remember this position* writes it and *Forget the saved position* removes it.
- In play: the *Sensor debug* panel on the play screen (position, gate distance, nudging by metres,
  arrow keys, *Stand at …* for the places this story names, compass, steps, no-fix, remember). The menu's
  *Teleport to the first clue* is the same aid from outside a story. Both take their targets from the
  loaded story's `Story.target_ids()` rather than from coordinates a screen keeps.
- In checks: `Sensors.dev_set_position(lat, lon, accuracy_m)`, `Sensors.dev_teleport_to("<target id>")`,
  `Sensors.dev_nudge(north_m, east_m)`, `Sensors.dev_set_fix(bool)`, `Sensors.dev_face_target(id)`,
  `Sensors.dev_set_heading(deg)`, `Sensors.dev_set_steps(count)`, `Sensors.dev_advance_steps(n)`,
  `Sensors.dev_save_sim_config()`, `Sensors.dev_clear_sim_config()`, and `Sensors.dev_set_permission(capability,
  state)` / `Sensors.dev_reset_permissions()`, which put the simulated phone's answer to a permission prompt into
  *not asked yet*, *allowed* or *refused* (OI-03). All of them return `false` instead of
  silently doing nothing when the mock provider is not the one answering GPS - assert that return value
  in any test you write.

Five behaviours to re-test whenever `platform/sensors/` changes:

- **Staleness**: after teleporting, a gate must read the new position immediately. A dev aid refreshes
  the cached reading itself, and `Sensors.current_location()` re-reads once a cached value is older than
  `READING_MAX_AGE_SECONDS`.
- **Accuracy**: `inside_radius()` widens a gate by half the reported accuracy and reports the radius it
  used in `effective_radius_m`, so an indoor 40 m reading does not fail a 60 m clue - and a 0 m reading
  300 m away does not pass one.
- **Metres, not degrees**: a nudge goes through `GeoMath.destination_lat_lon()`, so 100 m moves the phone
  100 m. A lat/lon delta would move it 11 km per metre and every gate would read a group miles away.
- **A permission state is not a sensor reading**: an unasked permission for a story that needs it gets
  explained before anything asks (`ui/screens/permissions.gd`), asking happens only from that screen or the
  permissions list in Settings, and a refused permission leaves the gate to its authored `fallback` rather than
  stopping the story (ADR-0018, OI-03).
- **A lost fix clears the cached position**: when `location()` fails, `current_location()` reports the
  failure rather than the last good reading, so a gate answers `available: false` instead of walking the
  story on a place the phone no longer stands at. `StoryConditions` puts that in `unavailable`, which is
  the state a step's `fallback` is authored for.

To exercise the real-provider path (it reports unsupported on a laptop, which is the point):

```bash
godot --path . -- --real-sensors        # Capabilities.describe() should say unsupported/unknown
```

Settings -> *Simulated sensors* is the same switch without a command line, and it takes effect on the
running providers immediately (`Sensors.rebuild_providers()`) - on either setting, every dev aid above
returns `false` and a gate says it cannot be answered rather than pretending. None of this proves a
phone's GPS: that is section 8 and OI-02.

## 6. Localisation

```bash
godot --headless --path . res://tests/l10n_checks.tscn
```

This scans every `tr("KEY")` in the codebase and fails if `l10n/ui.csv` has no `en` or `da` row, so
adding a UI string without a CSV row fails CI on purpose. It also compares the two rows of every key:
neither may be empty, and the placeholders a string asks for must match in count and order, because
`tr("NET_ROOM_RECREATED") % [old, new]` on a Danish row that dropped one `%s` is a crash rather than a
typo (OI-22).

To see the app in Danish: *Settings -> Language*, or set `"locale": "da"` in `user://settings.cfg`
before launching. Author strings in `l10n/ui.csv`, then re-import (`tools/run_checks.sh` does it, or
`godot --headless --path . --import`): the runtime reads the generated
`l10n/ui.<locale>.translation` files, not the CSV. Story text is separate, in
`content/stories/<id>/text/<locale>.json`, and `tools/story_lint.gd` fails a story whose `text_id`
has no entry.

## 7. When something goes wrong

- Menu -> *Developer tools -> Debug report* shows the log ring buffer (`Log.dump()`).
- A run that ends on the problem screen offers *Save diagnostics* -> `user://logs/latest.log`.
- `user://logs/run-<n>.log` is written without anyone asking: every 20 s while the buffer holds something
  new, on any error, on pause, on focus-out and on quit, with the last 5 runs kept. After a crash this is
  the file to ask for - the run that crashed is the run that could not ask for anything (OI-20).
- On a device with no console, those files are the only witness - ask for them.
- `-- --quiet` reduces noise when you are reading a long run's output.

## 8. What cannot be tested yet

- Real GPS, the Android location plugin and OS permission prompts - `docs/sensors_and_permissions.md`
  states the plugin API the wrapper expects. `-- --real-sensors` only proves the app degrades honestly.
  The PC debug sensor inputs (section 5) prove the gate maths, the readouts and the fallback path; they
  do not exercise a phone, and they do not close OI-02.
- The Android preset builds a signed debug APK (`tools/build_android.sh`) and the iOS preset exports an
  Xcode project that CI is set up to compile for the simulator unsigned (`tools/build_ios.sh`,
  `.github/workflows/ios.yml` - that job has not produced a build yet, so the compile is still a claim);
  no build has ever been installed on a phone, which is where OI-01, OI-02
  and OI-21 all still live. A device build, an archive and an App Store submission need an Apple account,
  a signing identity and a provisioning profile that no runner here has (OI-04).
- A `.pck` story pack: the JSON half of the download path is proven by `tools/download_smoke.sh`, the
  pack half has no fixture and nothing can build one yet (OI-27).
- A hosted relay: `services/` is an empty placeholder, so the relay you test against is the one you
  started yourself (OI-10).
- Pause, swipe-away and incoming-call behaviour on a device: `main/lifecycle.gd` handles them and the
  headless checks do not reach them (OI-21).

`docs/design/outstanding_issues.md` is the full list, each entry with what would close it.