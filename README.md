# Escape Tours

Story escapes you play on a phone while walking a real street. A story is a JSON package
(chapters, clues, gates, puzzles); the phone checks answers locally, and a small WebSocket
relay lets a group play one shared story on several phones.

Godot 4.6 / GDScript. Android first, iOS second; the relay runs headless with no export
template, so group play is testable today.

## Run it

```bash
godot --path .                                  # editor
godot --path . -- --dev                         # run the app with developer tools
godot --headless --path . -- --auto-play harbour_windows --auto-quit
```

Useful dev flags (after `--`), read by `main/dev_config.gd`:

| Flag | What it does |
| --- | --- |
| `--dev` | Force developer tools on (they are on by default outside release builds). |
| `--auto-play <story_id>` | Start a story immediately - the headless smoke test. |
| `--auto-join <CODE>` | Join a room immediately. |
| `--server ws://host:port` | Which relay to use (also `ESCAPE_TOURS_SERVER`, `user://dev_config.json`). |
| `--name <name>` | Player name announced in a room. |
| `--real-sensors` | Refuse the simulated sensor providers. |
| `--gps lat,lon[,accuracy]` | Stand the simulated phone at a coordinate, degrees and metres (also `ESCAPE_TOURS_GPS`). Dev runs only. |
| `--heading <degrees>` | The simulated compass (also `ESCAPE_TOURS_HEADING`). Dev runs only. |
| `--steps <count>` | The simulated step counter (also `ESCAPE_TOURS_STEPS`). Dev runs only. |
| `--no-gps` | Start with no position at all, which is the state a story's authored `fallback` exists for (also `ESCAPE_TOURS_NO_GPS=1`). Dev runs only. |
| `--unasked-permissions` | Put every permission this app declares back to *not asked yet* on the simulated phone, which is the state that explains a permission before the OS asks (ADR-0018). Dev runs only. |
| `--quiet` | Quieter logging. |

Simulated sensors are on by default (desktop has no GPS), which is why location gameplay can be played on
a laptop at all: the play screen carries a *Sensor debug* panel that walks the simulated phone by metres,
stands it at a place the loaded story names, and reports what each gate then measures. The menu's
*Teleport to the first clue* does the same from the menu. None of it is a phone's GPS - OI-02 stays open
until a real location plugin answers on a device (`docs/design/outstanding_issues.md`).

## Run the group relay

```bash
tools/run_server.sh                 # ws://0.0.0.0:9000
PORT=9411 tools/run_server.sh
```

Then point phones at `ws://<your machines LAN address>:9000` (Settings on the phone, or
`--server` on the command line). One phone hosts, the others join with the six-character code.

## Verify it

```bash
tools/run_checks.sh    # story lint + engine checks + relay checks + UI checks + localisation checks
tools/net_smoke.sh     # live relay test: a relay process plus client probes over WebSockets, in three
                       # scenarios - a two-phone room, a phone that drops its own socket, and the relay
                       # being killed under a host that is mid-story
```

Both exit non-zero on failure, so they are the CI entry points. `tools/run_checks.sh` runs
`godot --headless --import` first, which is also what regenerates `l10n/*.translation` from
`l10n/ui.csv`.

`docs/ops/testing.md` is the step-by-step manual test plan: playing a story by hand, group play
with two windows or a phone on the LAN, simulated sensors, and localisation.

## How it is laid out

| Directory | What lives there |
| --- | --- |
| `main/` | App shell: autoload wiring, screen router, session state, lifecycle, settings, dev config. |
| `engine/story/` | Story JSON -> `Story`/`StoryStep`, validation, loading, gates, answer checking, runtime. |
| `engine/puzzles/` | Puzzle implementations (`count_entry`, `text_entry`) registered in `engine/story/registry.gd`. |
| `engine/progression/` | Local saves in `user://` (progress is per story). |
| `engine/diagnostics/` | Ring-buffer log: `user://logs/latest.log` when asked, `user://logs/run-<n>.log` whether asked or not. |
| `story_store/` | Installed stories, install/verify/download, catalog API client. |
| `net/shared/` | Wire format (`NetMsg`), join codes, room snapshot - shared by client and relay. |
| `net/client/` | Transport (`Net` autoload) and the room-facing `SessionClient`. |
| `net/server/` | Headless relay: rooms, members, fan-out, rate limits. |
| `platform/` | Sensor providers, geo math, target registry, permissions. |
| `ui/` | Screens, theme metrics, safe area, HUD. |
| `content/stories/` | Bundled stories (`harbour_windows`). |
| `content/targets/` | Real-world targets (lat/lon/radius) a story can gate on. |
| `tests/`, `tools/` | Headless check scenes and the scripts that run them. |

## Decisions worth knowing before you change something

- Rules to follow when editing - `docs/design/guidelines.md`.
- What is unfinished or unproven, and what would close it - `docs/design/outstanding_issues.md`.
- Ideas to work through, added only when asked for - `IDEAS.md`.
- Answers are checked on the phone and never sent to the relay - `docs/decisions/ADR-0002-client-side-answers.md`.
- One Godot project holds both the app and the relay - `docs/decisions/ADR-0001-one-godot-project-for-app-and-relay.md`.
- A story is validated JSON, a puzzle type is a registered string - `docs/decisions/ADR-0003-a-story-is-data-validated-before-it-can-be-played.md`,
  `docs/decisions/ADR-0004-a-puzzle-type-is-a-registered-string-never-a-script-path.md`.
- Puzzle type contracts - `docs/puzzle_types.md`.
- Sensor/permission abstraction - `docs/sensors_and_permissions.md`.
- Running, porting and deploying locally - `docs/ops/running_locally.md`.
- Testing it - `docs/ops/testing.md`. The rest of the index - `docs/README.md`.

Stories install into `user://` because `res://` is read-only in an exported build. Saves are
per story id, so a group can replay a story from the beginning without losing another one.