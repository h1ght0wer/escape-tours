# Running it locally

## The app

```bash
godot --path .                        # editor: press F5
godot --path . -- --dev               # run with developer tools visible
```

Headless (no window) - what CI uses:

```bash
godot --headless --path . --quit-after 900 -- --auto-play harbour_windows --auto-quit
```

`--` starts Godot's *user* arguments; `main/dev_config.gd` reads them:

| Flag | Effect |
| --- | --- |
| `--dev` | Force developer tools on (default: on unless the build has the `release` feature). |
| `--auto-play <story_id>` | Jump straight into a story. |
| `--auto-join <CODE>` | Jump straight into a room. |
| `--server ws://host:port` | Relay to use. Also `ESCAPE_TOURS_SERVER=...` or `user://dev_config.json`. |
| `--tls-cert <file>` / `--tls-key <file>` | TLS for the relay (OI-08). Both or neither - a half-configured relay refuses to start rather than serve plaintext. Also `ESCAPE_TOURS_TLS_CERT` / `ESCAPE_TOURS_TLS_KEY`. |
| `--tls-trust <file>` | What a `wss://` client trusts when verifying the relay: the CA, or the self-signed cert itself. Also `ESCAPE_TOURS_TLS_TRUST`. |
| `--tls-insecure` | Skip certificate verification for a `wss://` relay - the LAN escape hatch for a self-signed cert. Also `ESCAPE_TOURS_TLS_INSECURE=1`. |
| `--name <name>` | Name announced in a room. |
| `--real-sensors` | Refuse simulated sensors. |
| `--gps lat,lon[,accuracy]` | Stand the simulated phone at a coordinate (degrees, and metres of accuracy). Also `ESCAPE_TOURS_GPS=...` or `user://dev_sensors.json`. |
| `--heading <degrees>` | The simulated compass. Also `ESCAPE_TOURS_HEADING=...`. |
| `--steps <count>` | The simulated step counter. Also `ESCAPE_TOURS_STEPS=...`. |
| `--no-gps` | Start with no position at all - the state a step's authored `fallback` exists for. Also `ESCAPE_TOURS_NO_GPS=1`. |
| `--unasked-permissions` | Put every permission this app declares back to *not asked yet* on the simulated phone - the state that makes the explanation screen come before a story (OI-03). |
| `--quiet` | Quieter logging. |
| `--catalog <url>` | Hosted catalog to offer in the story browser (*Refresh remote list*). `tools/download_smoke.sh` uses it against its own fixture server. Plain `http://` is accepted for a local test and logged, because a phone build refuses cleartext (ADR-0014). |

### Playing location gameplay on a PC

A laptop has no GPS, so the simulated provider (`platform/sensors/providers/mock_provider.gd`) is what a
location step is played against, and the flags above seed it. The first one that says something wins:

1. command line - `godot --path . -- --gps 55.69065,12.57221,40 --heading 90 --steps 1200`
2. environment - `ESCAPE_TOURS_GPS`, `ESCAPE_TOURS_HEADING`, `ESCAPE_TOURS_STEPS`, `ESCAPE_TOURS_NO_GPS`
3. `user://dev_sensors.json` -
   `{"latitude": 55.6917, "longitude": 12.5683, "accuracy_m": 8.0, "heading": 90.0, "steps": 1200}`
4. standing next to the first place the loaded story gates on

A mistyped coordinate is refused with a reason in the log rather than guessed, and an accuracy is in
metres, because `inside_radius()` widens a gate by half of it.

While playing on a PC, the play screen carries a *Sensor debug* panel (`game/play/debug_panel.gd`): it
reports where the simulated phone stands and what the current step's gate measures, moves it by
1 m / 10 m / 100 m / 1 km with buttons or the arrow keys, offers *Stand at …* for the places this story
actually names, sets the compass and the step count, can switch the simulated fix off to exercise a
step's fallback, and can remember the position into `user://dev_sensors.json` for the next run. It is
built only when `DevConfig.is_enabled()`, it is a widget inside the play screen rather than a screen, and
it disables its own controls and says so when the device itself answers GPS - it never invents a reading
(guidelines §8). The menu's *Teleport to the first clue* is the same aid, taking its target from the story
rather than from a coordinate written into a screen.

None of this is a phone's GPS. It proves the gate maths and the readouts; OI-02 (a real location provider
on Android and iOS) stays open until a device answers.

A phone's answer to a permission prompt is another thing a laptop can stand in for. `--unasked-permissions`
puts every permission this app declares back to *not asked yet*, which is the state that makes
`ui/screens/permissions.gd` appear in front of a story that needs it;
`Sensors.dev_set_permission(capability, state)` then moves that simulated phone between *not asked yet*,
*allowed* and *refused*. Neither is written to `user://dev_sensors.json`: the next run should start from a
phone that already said yes, not from a refusal somebody simulated an hour ago (ADR-0018). What a real OS
does after a refusal - whether it offers again, and what a *don't ask again* looks like - is open with OI-02
and OI-21.

## The relay

```bash
tools/run_server.sh                 # ws://0.0.0.0:9000
PORT=9411 tools/run_server.sh
```

The relay speaks plain `ws://` by default, which is what a private LAN needs (OI-08). TLS is opt-in
and fails closed at both ends: the relay serves `wss://` only when it is given a certificate *and*
a key, and refuses to start on half a configuration rather than quietly serving plaintext:

```bash
TLS_CERT=tests/fixtures/tls/server_cert.pem \
TLS_KEY=tests/fixtures/tls/server_key.pem tools/run_server.sh   # wss://0.0.0.0:9000
```

A client that dials `wss://` decides what to trust: a trusted file holding the CA (or the
self-signed cert itself) via `--tls-trust` / `ESCAPE_TOURS_TLS_TRUST`, the system trust store when
no file is given, or the explicit `--tls-insecure` / `ESCAPE_TOURS_TLS_INSECURE=1` escape hatch that
stops checking the certificate - the LAN workflow for a self-signed cert when no trusted file is at
hand. `tests/tls_checks.tscn` proves all of it against a real relay child process; a check with a
listener runs the listener in its own process, because one `MultiplayerAPI` holds one peer (ADR-0019).
What changes when a relay is public is still OI-08: release defaults, per-room tokens, and this note.

The same relay runs containerised - see `services/ops/docker/` (Dockerfile, compose) and
`services/ops/unraid/escape-tours-relay.xml` (Unraid template), with the network-side guide in
`docs/ops/exposing_the_relay.md`. The container is stateless for the same reason the process is:
a restart loses the rooms (ADR-0017), and the documented recovery is unchanged.

Then on the phone: **Settings -> Developer -> Relay address** (visible only in a dev build), or
`--server ws://<address>:9000` on the command line. Find this machine's LAN address with:

```bash
ip -4 addr show scope global | grep inet
```

A phone and a laptop must be on the same network, and the port must not be blocked. In a release
build the stored relay address is ignored: it can only be set by command line, environment or the
compiled-in default.

A client announces the group protocol it speaks (`NetMsg.GROUP_PROTOCOL`, currently 2) in `create_room`
and `join_room`; a relay refuses an older app with "this relay needs group protocol 2 or newer - update
the app". An old APK against a new relay therefore fails at the join screen instead of quietly fighting
the host for the story cursor (ADR-0015). `application/config/version` is what a story's
`min_app_version` is compared against, and the relay logs the version each client reports.

The relay also decides *who holds the room*: on join, when the host disconnects, and when a member's
request to move on has gone unanswered for 15 s (`RoomManager.HOST_RESPONSE_SECONDS`). Everyone is told
through the member list they already see, and the app says it out loud - *Bo is now the host and moves
the group* - because one writer means a writer that stops writing stops the room (ADR-0015).

A room lives exactly as long as its members do (ADR-0017). The relay writes no room state anywhere: a room
closes when its last member goes and is reaped after `ROOM_IDLE_TIMEOUT_S` (120 s) of silence. So restarting
the relay means **"restart the room, not the game"** - the phone that started a room starts the same story
again under a new code and says that code out loud, while a member is taken to the join screen to type in the
one it is given (OI-31). The new room is not a new game: the phone that re-hosts it seeds it from its own
progress - the story it is still standing in, or the `user://saves/` file it wrote on the way there - and the
rest of the group joins it on that step (OI-32). A host whose save this build cannot read says so instead of
announcing a step it cannot back.


## Verification

```bash
tools/run_checks.sh
```

runs, in order, against a throwaway `user://` (`XDG_DATA_HOME` points at a temp folder that the script
deletes), so a CI run cannot leave a save, a setting or an installed story in your own profile:

1. `godot --headless --import` - also regenerates `l10n/*.translation` from `l10n/ui.csv`.
   `project.godot` lists those compiled files rather than the CSV: in this engine build the
   runtime cannot load a `.csv` directly, only the `.translation` files the CSV import produces.
   Author `l10n/ui.csv`, then re-import; do not hand-edit the `.translation` files.
2. `tools/story_lint.tscn` - every story the app can see loads, validates, resolves its text
   ids and puzzle types.
3. `tools/schema_lint.tscn` - `content/schema/*.schema.json` still says what the engine's constants
   and validators do, and the bundled story plus the fixtures pass both.
4. `tests/engine_checks.tscn` - geo math, targets, the inverse of the distance maths a nudge needs,
   answer checking, story loading, a full playthrough, a blocked gate plus its fallback, save/resume,
   join codes, the sensor-gate fallback rule, the debug sensor inputs a PC run is played with (coordinate
   parsing, the environment seeds, nudging by metres, a gate widened by reported accuracy, no fix, the
   compass, steps, the saved simulated position, and every dev aid refusing when the device answers GPS
   itself), checksums, story ids, unsafe paths, installs and refusals, app versions and what a refusal
   offers.
5. `tests/relay_checks.tscn` - room lifecycle, host handover including a host that stops answering a
   request, late joiners, rate limits, who in the room cannot play the story, and the rule that answers
   never reach the relay.
6. `tests/tls_checks.tscn` - the TLS transport half of OI-08, against a real relay child process: the
   builders refuse a half-configured setup, the relay serves `wss://` and carries a whole room
   handshake including a join refusal, a client that trusts nothing is refused against a self-signed
   certificate (verification fails closed), the insecure escape hatch connects, and a half-configured
   relay refuses to serve at all. Readiness is proven by dialling through the production client, not
   by a TCP probe (ADR-0019).
7. `tests/ui_checks.tscn` - every script compiles, every screen App can route to builds, navigation
   and the back gesture behave, the Create button works, every puzzle type produces an answer its
   story accepts, a refused story ends on a screen that offers what could fix it, and the play screen's
   debug sensor panel moves the position a gate measures without ever leaving the story.
8. `tests/l10n_checks.tscn` - the CSV is imported, both locales resolve, and every `tr()` key in
   the code has an `en` and a `da` row.

```bash
tools/net_smoke.sh
```

starts a real relay process and runs client probes against it (`tools/net_probe.tscn`) in three scenarios:
create room and a second player joins, the host announces the start, the guest is refused when it tries to
publish a cursor, the guest asks the host to continue, the host's cursor arrives at the guest (ADR-0015);
then a member drops its own socket inside a room that is still playing and has to be back in the same room
by the same code, on the step the group reached, and presses the room offer the problem screen offers without
being moved out of the room (OI-31); then the relay is killed under a host that is **mid-story** and brought
back on the same port, and the host must dial back in, ask for the code it remembers, accept that the room is
gone, and host the same story again **on the step it had reached** for a second phone to join onto that same
step (ADR-0016, OI-32). Scenario 3 runs the survivor with `-- --drop-runtime`, so the only thing left to
resume a room from is the save it wrote - the case a phone that restarted has. Exit code 0 means all three
worked. Probes hand the join code and the reached step to each other through `user://net_probe_code.txt` and
`user://net_probe_step.txt`, which the script deletes first - inside the run's own temp profile, so your real
one is untouched.

```bash
tools/download_smoke.sh
```

serves `tests/fixtures/remote/` with `python3 -m http.server` and runs `tests/download_checks.tscn`
against it: a hosted catalog, a good loose JSON story pack that installs and plays, and the refusals
that must never install - a wrong digest, a missing digest, an id that is not a folder name, a file
list containing `..`, a non-JSON file in a JSON pack, a pack that 404s, and a story whose sensor gate
has no fallback. `user://` for the run is a temp folder (`XDG_DATA_HOME`), so nothing it installs
lands in your own story store. Re-publish the fixture digests with `tools/fixture_checksums.sh` after
editing a fixture file.

## Files the app writes

Everything user-generated goes to `user://` because `res://` is read-only in an exported build:

| Path | Contents |
| --- | --- |
| `user://settings.cfg` | Settings screen values. |
| `user://saves/<story_id>.json` | Per-story save: runtime state + progress summary, written with the shape it is (`schema_version`, currently 1). Read by two things: *Resume* in the menu, and the phone that re-hosts a room the relay lost (OI-32). A save this build cannot read - a newer shape, broken JSON, a field of the wrong kind, a file naming another story - is refused with a reason and never replaced by an automatic write; the app says so on the problem screen instead. Delete this file (or the whole `saves/` folder), or press *Start again and discard the unreadable save* there, to start a story from scratch. |
| `user://logs/latest.log` | The export: written by *Save diagnostics*, by a run that ends on the problem screen, and by a clean quit. |
| `user://logs/run-<n>.log` | The witness: this run's log, written by itself every 20 s while anything is pending, on any error, on pause and on quit. The last 5 runs keep theirs, older ones are dropped (OI-20). |
| `user://stories/<story_id>/` | A story installed from a downloaded pack: `story.json`, `manifest.json`, `text/*.json` (ADR-0014). |
| `user://stories/index.json` | The local story index: id, published checksum, version, source url, install time. |
| `user://stories/packs/<story_id>.pck` | A verified `.pck` kept after install, so a story bought from a hosted catalog still loads next launch. |
| `user://tmp/` | Download scratch only: `remote_catalog.json` and `<story_id>/` or `<story_id>.pck` while a download is in flight. Cleared when a download is refused. |
| `user://photos/` | Photo evidence from `photo_task`-style steps. |
| `user://dev_config.json` | Optional dev overrides, e.g. `{"server_url": "ws://192.168.1.20:9000"}`. |
| `user://dev_sensors.json` | The simulated position, accuracy, compass and steps: read at startup, written by the play screen's *Remember this position* (dev runs only). |
| `user://net_probe_code.txt` | Written by the host probe so the guest probe knows which room to join. |
| `user://net_probe_step.txt` | Written by the survivor probe so the joiner probe can prove it landed on the step the re-hosted room had already reached (OI-32). |

`user://` on Linux is `~/.local/share/godot/app_userdata/escape-tours/`, on Windows
`%APPDATA%\Godot\app_userdata\escape-tours`, on Android the app's private storage.

## Authoring a story

Copy `content/stories/harbour_windows/` and edit:

- `story.json` - `schema_version`, `id`, `title`, `entry`, chapters and steps. A step's
  `requires` gates progression (`always`, `flags`, `items`, `inside_radius`, `capability`,
  `steps_at_least`, `time_of_day`), `verify` declares how the answer is checked, `fallback` is what
  happens when the device cannot answer. A gate on `inside_radius`, `capability` or `steps_at_least`
  **must** declare `{"mode": "manual_confirm"}` or the story is refused (ADR-0008).
- `manifest.json` - version, locales, sensors and permissions the story needs, duration, players.
- `text/en.json`, `text/da.json` - every `text_id` referenced by the story. `tools/run_checks.sh`
  fails if one is missing.
- Targets a story gates on must exist in `content/targets/real_world_targets.json`.

`content/schema/story.schema.json`, `manifest.schema.json` and `catalog.schema.json` are the
machine-readable version of the same rules, and `tools/schema_lint.tscn` fails if they and the engine
stop agreeing. `tools/story_lint.tscn` runs the same validator a phone runs.

Bundled stories stay in `res://`. A story that arrives from a catalog installs into
`user://stories/<story_id>/`: publish the sha256 of its `story.json` (`sha256sum story.json`) in the
catalog entry, or the app refuses it and says why (ADR-0014). A loose folder of JSON can be served by
any web server - that is what `tools/download_smoke.sh` does with `tests/fixtures/remote/`. Art and
audio need a `.pck`, which nothing can build yet (OI-27).

## The Android debug APK

```bash
tools/build_android.sh
```

runs `tools/run_checks.sh` first and only then exports the `Android` preset headlessly to
`build/android-debug.apk`, so an APK that fails lint never gets built. It needs, all user-local:
JDK 17 at `$HOME/opt/jdk17` (a Temurin 17 tarball extracted there), the Android SDK at
`$HOME/android-sdk` (platform-tools, build-tools 34.0.0 and platforms/android-34 - adb is
`$HOME/android-sdk/platform-tools/adb`, which is not on a plain shell's PATH), and the 4.6.3.stable
export templates installed under `$HOME/.local/share/godot/export_templates/`. Override any of them
with `GODOT=`, `JAVA_HOME=`, `ANDROID_HOME=` or `APK=`.

The preset sets `gradle_build/use_gradle_build=true`, so the export is a real Gradle build: the
engine runs `android/build/gradlew validateJavaVersion clean assembleStandardDebug` with
`-Pexport_version_target_sdk=34 -Pexport_version_min_sdk=24` and then zipaligns and signs the
result. That needs the **Android build template** in the project, which the editor installs as
Project -> Install Android Build Template and a headless export cannot ask for; `build_android.sh`
installs it itself when it is missing or stale - `android/.build_version` naming the template
version, `android/build/.gdignore`, and `android/build/` unzipped from the templates'
`android_source.zip`. The first clean-tree run downloads Gradle and its dependencies (~1.2 GB into
`~/.gradle`) and takes eight minutes; every run after it is under three.

Three ways that export fails, all seen once each:

- `no version info for it exists` / `Android build version mismatch` - `android/.build_version` is
  missing or names another engine version. Godot compares its first line with the templates'
  `version.txt` (`4.6.3.stable`).
- AAPT2: `The file name must end with .xml or .png` on `android/build/res/mipmap*/icon.webp.import`
  - `android/build/.gdignore` was missing, so the editor scanned the Gradle project as game files,
  imported the icons Godot had copied there and left `.import` sidecars behind.
- `No export template found at the expected path: /tmp/tmp.XXXX/godot/export_templates/...` - a
  leaked `XDG_DATA_HOME` (a checks run, or an earlier terminal) points Godot's templates path at a
  temp directory. `build_android.sh` now refuses with that advice instead of exporting into a void.

And one way it does not fail but looks like it does: backgrounded from an interactive shell, the
build is SIGTTIN-stopped the moment `gradlew` touches stdin, and Godot waits for a stopped process
forever. Background it detached - `nohup setsid tools/build_android.sh < /dev/null > log 2>&1 &`.

Two settings decide whether the export works at all, and both are committed:

- `textures/vram_compression/import_etc2_astc=true` in `project.godot` `[rendering]`. Without it
  the headless export aborts during texture import; with it the export completes.
- `package/signed=true` in `export_presets.cfg`. With it false the export still succeeds and still
  writes an APK - an unsigned one, which `apksigner verify` then refuses. That failure mode is
  silent enough to cost an afternoon.

The APK is signed with the debug keystore Godot creates on the first Android export,
`$HOME/.local/share/godot/keystores/debug.keystore` (certificate DN `CN=Godot, OU=Godot Engine,
O=Stichting Godot, C=NL`). It carries APK Signature Scheme v2 and v3. Verify it with:

```bash
apksigner verify --verbose --min-sdk-version 24 build/android-debug.apk
```

Pass `--min-sdk-version 24`: bare `apksigner verify` defaults to min-sdk 1 and judges the APK
against the oldest Android, where the v1 JAR half is expected - this APK's v1 entries
(`META-INF/ANDROIDD.SF/.RSA`) are present but do not verify, and at minSdk 24 the v2 scheme is the
floor that matters. The badging is `app.escapetours`, versionCode 3, versionName `0.2.2`, minSdk
24, **targetSdk 34**; the version is kept in sync with `application/config/version` per ADR-0015
(was OI-13). `aapt2 dump xmltree --file AndroidManifest.xml` on that APK shows what OI-33 depends on:
`windowSoftInputMode=0x00000010` (`adjustResize`) and `resizeableActivity=true` on `GodotApp`, and no
`windowLayoutInDisplayCutoutMode` at all - the app is not drawing under the display cutout.

This is a debug build made on a laptop: it proves the export path and the signature, not a phone.
Installing it needs a device and `adb install -r build/android-debug.apk`; what a real GPS answers
is OI-02, and the lifecycle matrix is OI-21.

With a device on the end of adb, `tools/device_keyboard_check.sh` is the OI-33 half of the reading: it
prints the viewport Godot actually scales into at this phone's resolution, the installed APK's
`minSdk`/`targetSdk` (and says so plainly when that is 35+, where `adjustResize` is a no-op), and the
IME's real height converted into the design pixels `ScreenBase` compares against. It writes nothing to
the phone and installs nothing; the dumps land in `tmp/device/`. `--math-only --size 1080x2400` prints
the same geometry with no device involved.

## The iOS Xcode project

```bash
tools/build_ios.sh
SKIP_CHECKS=1 IOS_CONFIGURATION=Debug tools/build_ios.sh
```

The `iOS` preset exports an Xcode project rather than a binary: `build/ios/escape-tours.xcode.xcodeproj`,
its sources folder, the `.pck`, the Godot and MoltenVK xcframeworks, `Images.xcassets`, the launch screen
and `escape-tours.xcode-Info.plist` - about 440 MB of it. The export half runs on any OS Godot runs on
(it was written and checked on this Linux box); the `xcodebuild` half is the part that needs macOS, and
`build_ios.sh` says so and exits 0 rather than pretending. On macOS it then compiles the project for the
iOS simulator unsigned - `CODE_SIGNING_ALLOWED=NO`, no team id, no provisioning profile - which is as far
as a machine without an Apple account can get. `.github/workflows/ios.yml` runs exactly that on an Apple
runner and uploads the resulting `.app`. Note the architecture: Godot 4.6.3's iOS simulator slice is
x86_64-only in practice even though its folder says `ios-arm64_x86_64-simulator`, so `build_ios.sh` links
for whichever architecture the exported archive really contains and the artifact is an x86_64 simulator app
(Rosetta on an Apple Silicon Mac). `IOS_ARCH=arm64` forces the other choice; `ios.yml` prints the one used.
Either way the app is worth running: the project renders with `gl_compatibility` (`project.godot`), and the
iOS simulator supports only that renderer - unlike a Vulkan/MoltenVK build, which has to go to a device. An
Apple Silicon Mac can also run the exported iOS app natively by opening the project in Xcode and choosing
`My Mac` as the run destination.

The templates it exports with are looked up per OS, and mixing the two is the easiest way to get an export
that says the templates are missing on a machine that has them. macOS:
`~/Library/Application Support/Godot/export_templates/<version>/`. Linux:
`${XDG_DATA_HOME:-~/.local/share}/godot/export_templates/<version>/`. `GODOT_EXPORT_TEMPLATES_DIR`
overrides both, and the script prints the directory it settled on before it runs the export.

What the preset carries on purpose:

- `application/app_store_team_id="XXXXXXXXXX"`. The exporter refuses an empty team id, and CI has no
  Apple account, so it is a placeholder. Put your ten-character id there before building for a device,
  and set `application/export_project_only=false` if you want Godot to run the archive itself.
- `application/additional_plist_content` with `NSLocationWhenInUseUsageDescription`, because
  `PermissionFlow` declares that key (docs/sensors_and_permissions.md) and this engine build has no
  preset option for the location one. The camera sentence is a Godot option
  (`privacy/camera_usage_description`), and its Danish pair lands in `da.lproj/InfoPlist.strings`. Both
  are the same sentences `l10n/ui.csv` renders on the permission screen, and `tests/engine_checks.gd`
  fails when a permission `PermissionFlow` names is missing from either preset.
- `application/min_ios_version="14.0"`, `targeted_device_family=1` (iPhone), and both
  `capabilities/performance_*` flags off: the simulator runs the Compatibility renderer, and the Vulkan
  features those flags demand are not needed by this app's 2D screens.

Like `android/build`, the exported tree needs a `build/ios/.gdignore` or the editor scans it and writes
`.import` sidecars next to the asset catalog's PNGs. `build_ios.sh` writes it; the editor's own Export
dialog does not.

## Not built yet

`docs/design/outstanding_issues.md` is the tracked list. The ones that affect running it locally:

- A phone that has run the Android debug APK: the export builds and the signature verifies
  (`tools/build_android.sh`, above), but nothing has been installed on a device yet (OI-01), and
  real GPS on hardware is still the Gradle-build plugin question (OI-02; see
  `docs/sensors_and_permissions.md` for what the wrapper expects - the explanation UI in front of
  those prompts is built, that was OI-03). iOS remains a plan (OI-04).
- A hosted relay: `services/` is an empty placeholder, so today the relay is the one you start
  yourself (OI-10).
- A `.pck` story pack: the JSON download path is proven by `tools/download_smoke.sh`; nothing can
  build or test a Godot pack yet (OI-27).
- Audio and art in `assets/` are empty directories on purpose (OI-24).