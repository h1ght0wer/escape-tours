# ADR-0001: one Godot project holds both the app and the relay

Status: accepted (taken while scaffolding the group-play milestone).

## Context

Group play needs something always-on that keeps a room's member list and the group's story
progress. Two options: a separate backend project (Node/Go), or a headless Godot process
that shares the app's code.

## Decision

`net/server/` lives in this project and runs headless:

```bash
godot --headless --path . res://net/server/server_boot.tscn -- --port 9000
```

The protocol and the room state live in `net/shared/` (`NetMsg`, `RoomCode`, `RoomSnapshot`)
and are used unchanged by `net/client/` and `net/server/`. The relay is only allowed to use
`net/shared/` plus `engine/diagnostics/log.gd` - it must not reach into the story engine or
any UI, which is what keeps it liftable later.

## What it buys

- One definition of the wire format, so a client and relay cannot drift out of sync - the
  relay checks are (`tests/relay_checks.gd`) and the live two-process test
  (`tools/net_smoke.sh`) run against the real code path.
- Group play is testable today with no hosting, no export template and no docker.
- A room survives a host handover and a late joiner, because the relay - not a phone - holds
  the shared state.

## What it costs

- The relay carries Godot with it. A `godot` binary on a VPS is fine for local and small
  group play, but it is not the deployment you would choose for a public service.
- Net code must stay free of engine/UI dependencies, which needs discipline in review.

## When to revisit

When there is a hosted backend, swap `net/server/` for a Node/Go service that speaks the same
JSON envelope. `NetMsg`, `RoomCode` and `RoomSnapshot` are the contract to port; nothing in
`engine/` or `ui/` needs to change. `services/` is where those hosting notes belong - it is an empty
placeholder today (see OI-10 in `docs/design/outstanding_issues.md`).