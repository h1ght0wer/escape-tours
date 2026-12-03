#!/usr/bin/env bash
# Live relay test: headless relay processes plus client probes that talk to them over
# real WebSockets on localhost. This is the test that proves group play actually works.
#
#   tools/net_smoke.sh
#   PORT=9411 tools/net_smoke.sh
#
# Three scenarios:
#   1. host + guest       - a room, a second phone, and cursor ownership both ways (ADR-0015).
#   2. host + blip        - one phone drops its own socket inside a room that is still playing and has to
#                           come back into the same room by the same code, on the step the group reached,
#                           and press its room offer without being unseated (OI-07, OI-31).
#   3. survivor + joiner  - the relay is killed under a connected host and restarted on the same port.
#                           The host must notice, keep dialling, ask for the room code it remembers, accept
#                           that the room is gone, and host the same story again in a room a second phone
#                           can join (OI-07, ADR-0017) - **on the step it had reached**, not at the first
#                           one (OI-32). It runs with `-- --drop-runtime`, so what rebuilds the room is the
#                           save on disk rather than a live runtime, and the joiner must land on the same
#                           step.
set -uo pipefail

cd "$(dirname "$0")/.."

GODOT="${GODOT:-godot}"
PORT="${PORT:-9411}"
URL="ws://127.0.0.1:${PORT}"
TMP="$(mktemp -d)"

# Both probes and the relays get a profile of their own, so the join code a probe writes and any
# story or save it touches never lands in the developer's real user:// directory.
export XDG_DATA_HOME="$TMP/profile"
mkdir -p "$XDG_DATA_HOME"
# user:// for this project on Linux; probes write the join code here for each other.
USER_DIR="${XDG_DATA_HOME}/godot/app_userdata/escape-tours"
CODE_FILE="${USER_DIR}/net_probe_code.txt"
# The step the survivor had reached, which the joiner compares its own landing against (OI-32).
STEP_FILE="${USER_DIR}/net_probe_step.txt"

rm -f "$CODE_FILE" "$STEP_FILE"

echo "== import =="
"$GODOT" --headless --path . --import > "$TMP/import.log" 2>&1 || true

SERVER_PID=""

start_relay() {
  "$GODOT" --headless --path . res://net/server/server_boot.tscn -- --port "$PORT" >> "$TMP/server.log" 2>&1 &
  SERVER_PID=$!
  for _ in $(seq 1 40); do
    if grep -q 'Relay listening' "$TMP/server.log"; then
      return 0
    fi
    sleep 0.25
  done
  echo "relay never started listening on port $PORT" >&2
  return 1
}

# Scenario 2 needs the relay to die on purpose, so the pid it kills is always the live one.
stop_relay() {
  if [ -n "$SERVER_PID" ]; then
    kill "$SERVER_PID" 2>/dev/null
    wait "$SERVER_PID" 2>/dev/null
    SERVER_PID=""
  fi
}

cleanup() {
  stop_relay
}
trap cleanup EXIT INT TERM

echo "== scenario 1: a room, a second phone, and the cursor rules both ways =="
start_relay || exit 1

timeout 40 "$GODOT" --headless --path . res://tools/net_probe.tscn -- --role host --server "$URL" > "$TMP/host.log" 2>&1 &
HOST_PID=$!

sleep 5

timeout 40 "$GODOT" --headless --path . res://tools/net_probe.tscn -- --role guest --server "$URL" > "$TMP/guest.log" 2>&1
guest_code=$?

wait "$HOST_PID"
host_code=$?

stop_relay

echo
echo "== scenario 2: a phone drops out of a room that is still playing =="
rm -f "$CODE_FILE" "$STEP_FILE"
start_relay || exit 1

timeout 60 "$GODOT" --headless --path . res://tools/net_probe.tscn -- --role host --server "$URL" > "$TMP/blip_host.log" 2>&1 &
BLIP_HOST_PID=$!

sleep 5

timeout 60 "$GODOT" --headless --path . res://tools/net_probe.tscn -- --role blip --server "$URL" > "$TMP/blip.log" 2>&1
blip_code=$?

wait "$BLIP_HOST_PID"
blip_host_code=$?

stop_relay

echo
echo "== scenario 3: the relay dies under a host that is still playing =="
rm -f "$CODE_FILE" "$STEP_FILE"
start_relay || exit 1

# `-- --drop-runtime` is the harder shape: the survivor walks into the story, then leaves play, so the only
# thing left to rebuild the room from is the save it wrote on the way there (OI-32). The live-runtime shape
# is proven in `tests/ui_checks.gd::_check_a_recreated_room_keeps_its_step()`.
timeout 90 "$GODOT" --headless --path . res://tools/net_probe.tscn -- --role survivor --server "$URL" --drop-runtime > "$TMP/survivor.log" 2>&1 &
SURVIVOR_PID=$!

# Pull the relay out from under the survivor only once it has a room to lose, which is when its code
# appears, then bring a fresh relay back on the same port.
for _ in $(seq 1 60); do
  if [ -f "$CODE_FILE" ]; then
    break
  fi
  sleep 0.5
done
sleep 2
echo "-- killing the relay (pid $SERVER_PID) --"
stop_relay
rm -f "$CODE_FILE"
sleep 1
start_relay || exit 1

timeout 70 "$GODOT" --headless --path . res://tools/net_probe.tscn -- --role joiner --server "$URL" > "$TMP/joiner.log" 2>&1 &
JOINER_PID=$!

wait "$SURVIVOR_PID"
survivor_code=$?
wait "$JOINER_PID"
joiner_code=$?

stop_relay

echo
echo "--- relay log ---"
tail -n 40 "$TMP/server.log"
echo
echo "--- host probe ---"
tail -n 25 "$TMP/host.log"
echo
echo "--- guest probe ---"
tail -n 25 "$TMP/guest.log"
echo
echo "--- scenario 2 host ---"
tail -n 25 "$TMP/blip_host.log"
echo
echo "--- blip probe ---"
tail -n 30 "$TMP/blip.log"
echo
echo "--- survivor probe ---"
tail -n 40 "$TMP/survivor.log"
echo
echo "--- joiner probe ---"
tail -n 25 "$TMP/joiner.log"
echo
if [ "$host_code" -eq 0 ] && [ "$guest_code" -eq 0 ] \
  && [ "$blip_host_code" -eq 0 ] && [ "$blip_code" -eq 0 ] \
  && [ "$survivor_code" -eq 0 ] && [ "$joiner_code" -eq 0 ]; then
  echo "NET SMOKE OK"
  exit 0
fi

echo "NET SMOKE FAILED (host=$host_code guest=$guest_code blip_host=$blip_host_code blip=$blip_code survivor=$survivor_code joiner=$joiner_code)"
echo "logs kept in $TMP"
exit 1