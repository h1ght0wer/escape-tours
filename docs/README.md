# Documentation

## How to use these

- **Changing code?** Read `design/guidelines.md` first: it is the set of rules the project follows, and
  each rule names the mistake it prevents.
- **Deciding something that changes how a feature is built?** Write an ADR in `decisions/` (one page,
  with a `When to revisit` section) and add it to that folder's index.
- **Noticed something unfinished, unproven or deliberately deferred?** Add it to
  `design/outstanding_issues.md` with what would close it. Fixing it means deleting the entry.
- **Playing or testing the app?** `ops/running_locally.md` for commands and file paths,
  `ops/testing.md` for the step-by-step test plan and the expected check output.
- **Thinking about what to build next?** Ideas to work through live in
  [`../IDEAS.md`](../IDEAS.md) in the repo root. That file is the project owner's: entries go in when
  they want one recorded, and nobody else adds to it. An idea is neither an issue nor a decision: it
  becomes an ADR when it changes how something is built, and an OI entry when it turns out to be
  something that is broken or unproven.

## Index

| Document | About |
| --- | --- |
| [design/guidelines.md](design/guidelines.md) | The rules to follow: layer boundaries, naming, strings, story data, puzzles, navigation, relay, sensors, failure handling, GDScript and engine-version rules, screen rules, test rules, pre-push checklist. |
| [design/outstanding_issues.md](design/outstanding_issues.md) | OI-01 to OI-32, with the closed ones kept: shipping blockers (no export presets, no location plugin), group play (no TLS), content pipeline (story-pack `.pck` never packaged), robustness (checks inside the `.pck`), localisation and accessibility. Closed recently: a permission is explained before this phone is asked for it, a group whose relay restarted keeps the step its host had reached, a mounted story pack is provisional and stops being offered when its file goes, a save declares its shape and an unreadable one is refused rather than overwritten, a phone that loses its relay dials back into its room, what a phone that gave up on a room is offered instead of a dead end, whether rooms are persisted (they are not, by decision), the cursor conflict and what a stalled host means, what a refusal offers a player, measured room bursts, checks writing into a developer's profile, the download path. |
| [design/review_log.md](design/review_log.md) | Decisions taken while the project owner was not available to review them, one entry per commit: what was chosen, what was rejected and why, what was verified and what is still unproven. Written for review, not as a rule - confirm it, rewrite it or revert it. |
| [design/code_review.md](design/code_review.md) | Read-only review of June 2026 focused on usability and stability: seven findings ordered by impact (the join-code field wiping itself, the room-code collision fallback that can only produce an invalid code, the missing client-side idle watchdog, stringly-typed gate detection, name handling drift, a decoupled code-length constant, wall-clock rate limiting), each with file references and a suggested change, plus what was checked and found sound. Owner-approved June 2026: all seven fixed, with the disposition table recording what changed per finding and what remains unproven (the watchdog trigger on real hardware). |
| [decisions/README.md](decisions/README.md) | Index of ADR-0001 to ADR-0018, with a line each. |
| [puzzle_types.md](puzzle_types.md) | The registered puzzle types, the `PuzzleBase` contract, the `verify` methods, and how to add a type. |
| [sensors_and_permissions.md](sensors_and_permissions.md) | Sensor layering, providers, permission mapping, gate staleness and accuracy, and what a native location plugin must implement. |
| [ops/running_locally.md](ops/running_locally.md) | Commands, dev flags, running the relay, every `user://` path the app writes, authoring a story. |
| [ops/monitoring.md](ops/monitoring.md) | The relay's read-only monitoring endpoint: live games and client-reported errors, the `MONITOR_PORT`/`MONITOR_TOKEN` wiring for every deployment path, and the endpoints `/`, `/games.json`, `/errors.json`, `/health`. |
| [ops/ci_and_releases.md](ops/ci_and_releases.md) | The two GitHub workflows: what runs on push and on a `v*` tag (checks, Android debug APK, the GHCR relay image, the release), the one-time repo/GHCR setup, and installing the relay on Unraid from the template. |
| [ops/testing.md](ops/testing.md) | The four test levels, the expected output of each suite, manual play-through scripts, group play with two windows or a phone, localisation, diagnostics, and what cannot be tested yet. |
| [../IDEAS.md](../IDEAS.md) (repo root) | Ideas to work through, kept by the project owner and added on demand. Not a place to add entries unprompted. |

## The decisions, in one paragraph each

- **ADR-0001** the app and the WebSocket relay are one Godot project, and `net/server/` may only use
  `net/shared/` plus the log.
- **ADR-0002** answers are checked on the phone; the relay stores room state and a sanitised story
  cursor, never answers.
- **ADR-0003** a story is a validated JSON package with no `res://` references.
- **ADR-0004** a puzzle type is a string registered in `PuzzleRegistry`, and only `AnswerChecker` decides
  whether an answer is right.
- **ADR-0005** one persistent `Main` scene; screens are a `Router` stack inside it.
- **ADR-0006** `App` owns navigation; a screen owns its own back behaviour.
- **ADR-0007** sensors are capabilities resolved per call, with the simulated provider answering by
  default.
- **ADR-0008** a gate the device cannot measure falls back to authored `manual_confirm`; a gate the group
  has not reached stays closed.
- **ADR-0009** every UI string is a `tr()` key with `en` and `da` rows in `l10n/ui.csv`, checked against
  the code.
- **ADR-0010** checks are headless Godot scenes driven by `CheckReport`, time-boxed by
  `tools/run_checks.sh`; no test framework is vendored yet.
- **ADR-0011** everything the app writes goes to `user://`, saves are one JSON file per story.
- **ADR-0012** group progress is whole-cursor, last-write-wins, with the relay sanitising and limiting
  but never judging. Superseded by ADR-0015; its relay limits still stand.
- **ADR-0013** an engine API is used only after this engine build has been shown to have it, or guarded
  so its absence degrades.
- **ADR-0014** a downloadable story publishes the sha256 of its own `story.json` or is refused; story ids
  are treated as untrusted; a refusal is a refusal to install or start, never a deletion, and it is shown
  to the player and reported to whoever published the catalog.
- **ADR-0015** the group's story cursor has one writer: the host publishes `game_started` and
  `step_advanced`, every other member publishes facts about itself, and a fact may only reach
  `StoryRuntime.complete_step_from_group()` / `confirm_gate_from_group()`. Two phones solving the same
  clue therefore move the group once, and `min_app_version` is compared against the app's own version.
- **ADR-0016** a lost connection is retried rather than reported: `ReconnectPolicy` owns the bounded
  schedule, `Net.keep_room_alive` is what separates a player who left from a socket that died, a phone
  that comes back asks for the room by the code it remembers, and only the phone that started a room may
  start it again - under a new code the group is told about.
- **ADR-0017** a room is not a durable object: `RoomSnapshot` is a live roster plus the latest cursor, the
  relay writes no room state to disk, and a relay restart is recovered by the room *code* - the phone that
  started the room starts it again (`recreated`), a member is told to ask for the new code. Persisting a
  cursor is deferred behind a relay that outlives its group (OI-10); the group's step surviving on the host's
  phone was OI-32 and is now what `recreated` does, which is why the ADR carries an amendment.
- **ADR-0018** a permission is explained before this phone is asked for it: a story whose manifest needs a
  permission the OS has never been asked about gets a rationale screen first (`ui/screens/permissions.gd`),
  the rationale is a UI row rather than story text, a phone that already refused is not nagged because a
  gated clue has an authored fallback (ADR-0008), and Settings is where a refusal is found again.
