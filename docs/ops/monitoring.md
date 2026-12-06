# Monitoring the relay

The relay process can run a second, read-only HTTP endpoint next to the WebSocket listener
(`net/server/monitor_http_server.gd`). It answers two questions about a live relay without touching
it: *which games are running right now*, and *what problems are the phones reporting*.

It is deliberately not a web framework: one `TCPServer` polled on the main thread, HTTP/1.0 with
`Connection: close`, no request bodies, no caching. Everything it shows is what `RoomManager`
already keeps in memory - when the relay restarts, the counts start over.

## Turning it on

The port is resolved in this order (first hit wins):

1. `--monitor-port <n>` on the relay command line
2. `ESCAPE_TOURS_MONITOR_PORT` in the environment
3. the engine default: **9001**

`0` disables the endpoint entirely; the relay then serves rooms exactly as it did before this
existed. A port that is already taken does not stop the relay - it logs the reason and keeps
serving rooms without monitoring.

```bash
godot --headless --path . res://net/server/server_boot.tscn -- --port 9000 --monitor-port 9001
MONITOR_PORT=9001 tools/run_server.sh        # same thing through the wrapper script
```

The token is resolved the same way: `--monitor-token` beats `ESCAPE_TOURS_MONITOR_TOKEN`. When no
token is set the endpoint is open to anyone who can reach the port - fine on a home LAN, the same
posture as the relay itself, but set a token before exposing the port to anything wider. When a
token is set, every request must carry `Authorization: Bearer <token>` or it gets a 401.

## Endpoints

| Path | What it is |
| --- | --- |
| `/` | The dashboard: a self-refreshing page (every 5 s) with the live-games table, client errors by context/stage, and the ten most recent error reports. Plain table markup so it stays readable from a phone. |
| `/games.json` | The live rooms as a JSON array: `code`, `members`, `started`, `host`, `idle_seconds`, `client_errors`, `last_client_error`. |
| `/errors.json` | Relay-wide client errors: `total`, `by_context_stage` (a `context/stage` key to a count), `recent` (the last 50 reports: peer, key, trimmed message, app version, timestamp). |
| `/debug.json` | The verbose debug buffer: `click_total`, `log_total`, `recent` (the last 200 debug events: peer, type, whitelisted payload, timestamp). See "Where the debug events come from". |
| `/health` | `{"status": "ok"}` - for uptime checks. When a token is set it is protected like every other path. |
| anything else | 404. |

```bash
curl -s http://127.0.0.1:9001/games.json
curl -s -H "Authorization: Bearer $ESCAPE_TOURS_MONITOR_TOKEN" http://relay.example:9001/errors.json
```

Requests larger than 16 KiB are refused with 431; there is nothing here to POST to.

## Where the client errors come from

`NetClient.report_error(message, context, stage)` (`net/client/net_client.gd`) sends a
`client_error` message whenever the app logs at ERROR level, as long as
`report_errors_to_relay` is on (it is, by default). The relay counts them in `RoomManager`:
relay-wide total, per `context/stage` key, and the last 50 reports. A peer that is in a room also
marks its room, which is what the dashboard's per-room error cell shows. These messages are
rate-limited by the relay's guard like every other client message, and they are **not** fanned
out to the room - a phone reporting its own problem never interrupts the game.

## Where the debug events come from

With the **Verbose debug logging** setting on (Settings -> developer section, dev builds only),
the client autoload `DebugLogger` (`net/debug/debug_logger.gd`) ships two kinds of event to the
relay: `debug_click` (every `BaseButton` press, with the screen path) and `debug_log` (every line
the app logs at or above its threshold). The client queues them and flushes a few per second so a
busy screen cannot trip the relay's guard; the queue is bounded, and the oldest events are dropped
when it overflows.

The relay buffers them in a bounded ring buffer (`RoomManager.MAX_DEBUG_EVENTS`, 200 entries) and
serves the buffer at `/debug.json`. Like client errors, these messages are rate-limited by the
guard and are **not** fanned out to the room. The setting is off by default: it exists to watch a
developer's own device during a session, not as an always-on telemetry channel.

## Deployment paths

- `tools/run_server.sh` forwards `MONITOR_PORT` only when it is set, so the engine default applies.
- The Docker image (`services/ops/docker/`) sets `ENV MONITOR_PORT=9001`, `EXPOSE`s it, and
  `docker-compose.yml` maps `9001:9001` and passes `MONITOR_PORT`/`ESCAPE_TOURS_MONITOR_TOKEN`.
- The Unraid template (`services/ops/unraid/escape-tours-relay.xml`) exposes *Monitor port* and
  masked *Monitor token* config fields the same way.