# Checks

There is no unit-test framework in this project yet (no GUT, no gdUnit) - deliberately, because
adding one is a dependency decision worth making on purpose rather than by accident. What exists
instead is enough for CI today: scenes that run headless, assert named conditions, and exit
non-zero when something is wrong.

Run everything with `tools/run_checks.sh`. Run one area while working on it:

```bash
godot --headless --path . res://tests/engine_checks.tscn
godot --headless --path . res://tests/relay_checks.tscn
godot --headless --path . res://tests/ui_checks.tscn
godot --headless --path . res://tests/l10n_checks.tscn
godot --headless --path . res://tools/story_lint.tscn
godot --headless --path . res://tools/schema_lint.tscn
tools/download_smoke.sh      # needs its fixture web server
tools/net_smoke.sh           # needs its relay process
```

| Scene | What it protects |
| --- | --- |
| `engine_checks.tscn` | Geo math, target registry, every answer method, story loading in two locales, a full playthrough with gates/items/flags, a blocked gate plus its authored fallback, save and resume, join codes, the sensor-gate fallback rule for all three sensor rules, checksum strictness, story ids and unsafe paths, installs that refuse and installs that succeed, app versions (`min_app_version` compared, not just present) and what each kind of refusal offers instead - an installed story this app is too old for is marked `REFUSAL_APP_VERSION`, a story nobody published is `REFUSAL_CATALOG` - and group facts applied to a runtime: a fact about a step this phone is not on is refused, the same clue solved by two members moves the group once, and a group confirmation opens the local gate. |
| `download_checks.tscn` | The download path over real HTTP: a hosted catalog fetched, refused entries reported with their reasons, a good loose JSON pack installed and played, a wrong or missing digest refused, a `.pck` that 404s, a story refused before it is installed because this build cannot play it, a catalog story this phone lacks refused as the kind that offers to fetch it, and no scratch left behind. Run it with `tools/download_smoke.sh`. |
| `relay_checks.gd` / `relay_checks.tscn` | Room create/join/leave, host handover, stale-member reaping, late joiners landing on the right step, rate limits and room/member caps, snapshot round trips, that answers are never relayed, cursor ownership (a member's `step_advanced` and `game_started` are refused and change nothing, the host's are not), the `group_protocol` handshake that refuses an app that predates it, `story_unavailable` reaching the room as one bounded line and marking that member in the member list until it publishes something else, the host-stall rule (a request held against the host, asking alone not enough, a cursor answering it, a promoted member moving the group while the old host is refused, no handover twice, and the relay's own timer running the pass), the reconnect schedule a dropped phone follows (`ReconnectPolicy`: six retries on a growing wait, 47 s in total and inside the relay's own room lifetime, a give-up that says how many tries it spent, and a player who left a room never dialled back into it), and a measured burst: what a full room solving one clue in the same window costs the host against the guard. The monitoring endpoint is checked too - relay-wide and per-room client-error counts, the `recent[]` retention, that an error is never fanned out to the room, and the HTTP layer (200/401/404, bearer token, dashboard HTML) driven through `MonitorHttpServer._handle_request` with no sockets at all - see `docs/ops/monitoring.md`. |
| `ui_checks.tscn` | Every `.gd` in the project compiles, every screen App can route to loads and builds with translated headings, the play screen paints the step it opened on, the back gesture behaves (two presses to leave a story), the Create button on the hosting screen works, every registered puzzle produces an answer its story accepts, a member who cannot load the story the host started ends on the problem screen with the reason instead of in a half-built play screen - while the room hears that it happened and the lobby says who cannot play - each kind of refusal arrives as the offer it should (Download, "update the app", "not in this relay's catalog"), a host handover is said out loud on the play feed and in the lobby, and a phone whose relay dropped says "reconnecting, attempt 2 of 6" on the screen it is already on - with the group line back in place once the room is back, and the give-up sentence on the problem screen when the dialling stops. |
| `l10n_checks.tscn` | `l10n/ui.csv` imported as translations, both locales resolve, and no `tr()` key in the codebase is missing a row. |
| `tools/schema_lint.tscn` | `content/schema/*.schema.json` still names the kinds, rules, methods, pack types, patterns and paths the engine constants name - including the app-version pattern `AppVersion` uses - and the bundled story plus the fixtures pass the real validator. |

`tests/check_report.gd` (`CheckReport`) is the shared assertion helper: `check(label, condition)`,
`check_eq(label, got, expected)`, `report()` returns the exit code.

The relay checks drive `RoomManager` through a recording stand-in for `WsServer`, so they need no
sockets - including `ReconnectPolicy`, which is checked as the schedule it is rather than as a socket.
The socket path itself is covered by `tools/net_smoke.sh`: a real relay plus client probes
(`tools/net_probe.gd` - `host`, `guest`, `blip`, `survivor`, `joiner`) run in three scenarios, a cursor
round trip, a member that drops its own socket inside a live room, and a relay that is killed and
restarted under a playing host. The download checks need a web server, which
`tools/download_smoke.sh` provides with `python3 -m http.server` over `tests/fixtures/remote/`; the
fixture catalog and story packs there are deliberately broken one way each, and their published
digests are re-written by `tools/fixture_checksums.sh`.

`tests/fixtures/valid/` and `tests/fixtures/invalid/` hold story folders the offline checks install or
refuse. `tests/unit/` and `tests/integration/` are still empty placeholders: if a test framework is
adopted, that is where its suites go, and these scenes become its suites.

Which suite to extend when you change something - and what to run before pushing - is in
`docs/design/guidelines.md` §12 and §14. `docs/decisions/ADR-0010-checks-are-headless-godot-scenes-not-a-test-framework.md`
explains why the checks are Godot scenes rather than a test framework.