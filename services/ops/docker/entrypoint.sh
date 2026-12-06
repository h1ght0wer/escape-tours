#!/usr/bin/env bash
# Container entrypoint for the escape-tours relay.
#
#   docker run -p 9000:9000 escape-tours-relay            -> ws://0.0.0.0:9000
#   PORT=9411 docker run -p 9411:9411 escape-tours-relay
#
# TLS is opt-in and fails closed in net/server/server_boot.gd (OI-08): set both
# ESCAPE_TOURS_TLS_CERT and ESCAPE_TOURS_TLS_KEY (paths inside the container)
# and the relay serves wss:// instead; a half-configured pair stops it with a
# reason rather than quietly serving plaintext. DevConfig reads those variables
# straight from the environment, so nothing has to be translated here - only the
# port is a command-line flag.
set -euo pipefail

PORT="${PORT:-9000}"
# Monitoring endpoint (docs/ops/monitoring.md): MONITOR_PORT=0 disables it, a token is optional
# and read straight from ESCAPE_TOURS_MONITOR_TOKEN by DevConfig (env passthrough, no translation).
MONITOR_PORT="${MONITOR_PORT:-9001}"

exec godot --headless --path /app res://net/server/server_boot.tscn -- --port "$PORT" --monitor-port "$MONITOR_PORT"