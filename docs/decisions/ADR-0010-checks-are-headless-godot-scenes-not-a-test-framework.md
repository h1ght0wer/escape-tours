# ADR-0010: checks are headless Godot scenes, not a test framework

Status: accepted (provisional - a test framework is a decision worth making deliberately).

## Context

The app's interesting behaviour needs the app: autoloads, real scenes, a real
`WebSocketMultiplayerPeer`, real story JSON, real `user://` files. A test framework that instantiates
plain objects would test a shadow of the game. There is no CI service wired up yet either, so the
entry point has to be a shell script that returns a useful exit code.

## Decision

Each check is a Godot scene run headless, and `tests/check_report.gd` (`CheckReport`) provides the
assertions: named `check()` / `check_eq()`, `ok` / `FAIL` lines, a `PASS [suite] n checks` summary
and a non-zero exit code on failure.

| Entry | Covers |
| --- | --- |
| `tools/story_lint.tscn` | every visible story loads, validates, resolves text ids and puzzle types |
| `tests/engine_checks.tscn` | geo math, targets, every answer method, story load in en+da, a full playthrough, gate plus fallback, save/resume, join codes |
| `tests/relay_checks.tscn` | room lifecycle, host handover, late joiners, rate limits, answers never relayed |
| `tests/ui_checks.tscn` | every `.gd` compiles, every registered screen builds, navigation and back behaviour, the Create button, every puzzle type answers |
| `tests/l10n_checks.tscn` | CSV imported, both locales resolve, every `tr()` key has a row |
| `tools/net_smoke.sh` | a real relay process plus host and guest probes over WebSockets |

`tools/run_checks.sh` imports first, then runs each scene under
`timeout ${CHECK_TIMEOUT:-300}`. The timeout is not decoration: a scene whose own script failed to
load leaves Godot idling instead of failing, which once turned a broken check into a hang.

`tests/unit/` and `tests/integration/` are empty placeholders, and `addons/` is empty: no test
addon (GUT or similar) is vendored. That is a decision, not an oversight - see "when to revisit".

## What it buys

- CI is `tools/run_checks.sh` and `tools/net_smoke.sh`, both exit-code driven, no toolchain beyond
  Godot, and both runnable on a laptop in a minute.
- Checks exercise the same code path a player walks, including the relay and the file system.
- A failure prints the thing that broke in the words a player would use.

## What it costs

- Checks live in `res://`, so they ship inside the exported `.pck` unless the export preset excludes
  `tests/` and `tools/` (OI-18).
- A check scene can hang, and a check that cannot load hides its own failure - the documented triage
  order is parse/load errors first, then unknown class names, then failed assertions.
- No fixtures, no parameterised cases, no coverage numbers. Adding a case means writing a scene.

## When to revisit

When the suites start duplicating themselves - many near-identical `check()` calls over story
variants - adopt a framework (GUT in `addons/`, `tests/unit/` as its home) and keep these five
scenes as smoke tests. Keep `CheckReport` either way: it is what the shell scripts speak.
