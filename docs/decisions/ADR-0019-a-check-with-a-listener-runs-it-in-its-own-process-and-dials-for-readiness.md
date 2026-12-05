# ADR-0019: a check with a listener runs it in its own process, and proves readiness by dialling

Status: accepted. Explains how the transport half of OI-08 is proven. Stands on ADR-0010, which made
checks headless Godot scenes, and ADR-0013, which is what made the `StreamPeerTCP` finding below a
fact instead of a belief.

## Context

OI-08 added TLS to the relay path: `net/shared/tls_setup.gd` builds the `TLSOptions` both ends need,
the relay serves `wss://` when it is given a certificate and a key, and a client verifying a `wss://`
server trusts a file, the system store, or the explicit `--tls-insecure` escape hatch. Proving that
path end to end needs a listener and a client in the same run, and this engine build has two properties
that decide how that run is structured:

- A `SceneTree`'s `MultiplayerAPI` holds exactly one `multiplayer_peer`. An in-process `WsServer` and
  client fight over it: the client peer replaces the server peer and the listener stops being polled.
  The symptom is a TLS handshake failure that is not one - the client never gets a connection to fail
  on. The first attempt at this check lost an afternoon to exactly that.
- `StreamPeerTCP`'s status never leaves `STATUS_CONNECTING` headless in this build - even against a
  listener that has already accepted the connection - so a TCP port probe would report "not listening"
  forever (ADR-0013: an engine API is used only after this build has been shown to have it, and this
  one does not have the behaviour a port probe needs).

The production client path reports honestly headless: `WebSocketMultiplayerPeer` fires
`connection_failed` (with the mbedtls reason in the log) when a handshake or verification fails, and
`connected_to_server` when it succeeds. `tools/net_smoke.sh` already relies on that.

## Decision

**A check that needs a listener runs the listener in its own process**, the way production runs the
relay (`tools/run_server.sh`, `tools/net_smoke.sh`). `tests/tls_checks.gd` spawns
`res://net/server/server_boot.tscn` with `OS.create_process` for the same reason. No check holds a
server peer and a client peer inside one `MultiplayerAPI`.

**Readiness and failure are proven by dialling through the production transport**, not by a TCP probe
or a fixed sleep: the check polls `Net.connect_to_server()` until the production client's own signals
answer (`connected_to_server` / `connection_failed`), with a bound per phase. A refusal that never
arrives is the bug being checked for, so the wait has to cover the dial timeout plus the handshake.

TLS itself stays opt-in and fail-closed at both ends (that part belongs to OI-08, which stays open):
a relay given a cert without a key refuses to serve at all rather than quietly falling back to
plaintext, and a client that trusts nothing is refused against a self-signed certificate rather than
continuing quietly. The escape hatch is explicit (`--tls-insecure` / `ESCAPE_TOURS_TLS_INSECURE`),
never a fallback, and a plain `ws://` setup needs none of it.

## Cost

The TLS check spawns and kills child processes and owns a port (9573 by default, `TLS_CHECK_PORT` to
move it). It is the only check suite that opens real sockets, and `tools/run_checks.sh` time-boxes it
like the others. A listener check cannot reuse `tests/relay_checks.gd`'s `RecordingServer`, which
never binds: the transport has to be real for the thing being checked.

## When to revisit

An engine build where `MultiplayerAPI` can hold more than one peer, or where headless `StreamPeerTCP`
reports status honestly, would let the check run in-process and drop the child process.