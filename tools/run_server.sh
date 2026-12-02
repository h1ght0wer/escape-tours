#!/usr/bin/env bash
# Starts the local WebSocket relay so phones on the same wifi can join a group game.
#
#   tools/run_server.sh            -> ws://0.0.0.0:9000
#   PORT=9411 tools/run_server.sh
#
# Find this machine's LAN address with: ip -4 addr show scope global | grep inet
set -uo pipefail

cd "$(dirname "$0")/.."

GODOT="${GODOT:-godot}"
PORT="${PORT:-9000}"

exec "$GODOT" --headless --path . res://net/server/server_boot.tscn -- --port "$PORT" --dev