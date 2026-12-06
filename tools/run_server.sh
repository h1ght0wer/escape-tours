#!/usr/bin/env bash
# Starts the local WebSocket relay so phones on the same wifi can join a group game.
#
#   tools/run_server.sh            -> ws://0.0.0.0:9000
#   PORT=9411 tools/run_server.sh
#   MONITOR_PORT=9101 tools/run_server.sh   -> monitoring on :9101 (0 disables it)
#
# TLS (OI-08) is opt-in; both variables must be given together, or the relay refuses:
#
#   TLS_CERT=tests/fixtures/tls/server_cert.pem \
#   TLS_KEY=tests/fixtures/tls/server_key.pem tools/run_server.sh
#                                       -> wss://0.0.0.0:9000
#
# Find this machine's LAN address with: ip -4 addr show scope global | grep inet
set -uo pipefail

cd "$(dirname "$0")/.."

GODOT="${GODOT:-godot}"
PORT="${PORT:-9000}"
MONITOR_PORT="${MONITOR_PORT:-}"
TLS_CERT="${TLS_CERT:-}"
TLS_KEY="${TLS_KEY:-}"

# The monitoring endpoint (docs/ops/monitoring.md) listens on MONITOR_PORT next to the relay
# (default 9001, from DevConfig); 0 disables it. It is only forwarded when set, so the engine
# default applies otherwise.
MONITOR_ARGS=()
if [ -n "$MONITOR_PORT" ]; then
	MONITOR_ARGS=(--monitor-port "$MONITOR_PORT")
fi

TLS_ARGS=()
if [ -n "$TLS_CERT" ] || [ -n "$TLS_KEY" ]; then
	if [ -z "$TLS_CERT" ] || [ -z "$TLS_KEY" ]; then
		echo "TLS needs both TLS_CERT and TLS_KEY; refusing to start (OI-08 fails closed)." >&2
		exit 1
	fi
	TLS_ARGS=(--tls-cert "$TLS_CERT" --tls-key "$TLS_KEY")
fi

exec "$GODOT" --headless --path . res://net/server/server_boot.tscn -- --port "$PORT" --dev "${TLS_ARGS[@]}" "${MONITOR_ARGS[@]}"