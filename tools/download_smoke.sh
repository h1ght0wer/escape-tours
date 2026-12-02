#!/usr/bin/env bash
# Live story-download test: a fixture web server plus a headless Godot that really fetches a
# hosted catalog and really installs loose JSON story packs from it (ADR-0014).
#
#   tools/download_smoke.sh
#   PORT=8091 tools/download_smoke.sh
#
# The server is python3's http.server serving tests/fixtures/remote/, which is exactly the
# publishing method an author without Godot has: a folder of JSON and a catalog that publishes the
# sha256 of each story.json. Plain http on localhost only - a phone build refuses cleartext.
#
# user:// for this run lives under a temp folder (via XDG_DATA_HOME, which is where Godot puts
# user:// on Linux), so the suite never touches the story store of a developer machine and a
# leftover from an earlier run cannot hide a refusal.
set -uo pipefail

cd "$(dirname "$0")/.."

GODOT="${GODOT:-godot}"
PORT="${PORT:-8087}"
FIXTURES="tests/fixtures/remote"
CATALOG_URL="http://127.0.0.1:${PORT}/catalog.json"
TMP="$(mktemp -d)"
USER_DATA="$TMP/userdata"
mkdir -p "$USER_DATA"

if ! command -v python3 >/dev/null 2>&1; then
  echo "python3 is required to serve the download fixture"
  exit 1
fi

echo "== fixture checksums =="
tools/fixture_checksums.sh --check || exit 1

echo
echo "== import =="
"$GODOT" --headless --path . --import > "$TMP/import.log" 2>&1 || true

python3 -m http.server "$PORT" --bind 127.0.0.1 --directory "$FIXTURES" > "$TMP/server.log" 2>&1 &
SERVER_PID=$!

cleanup() {
  kill "$SERVER_PID" 2>/dev/null
  wait "$SERVER_PID" 2>/dev/null
}
trap cleanup EXIT INT TERM

sleep 2

echo
echo "== res://tests/download_checks.tscn =="
# Godot's --user-data-dir swallows the scene path in this engine build, so the isolation is done
# with the environment variable Godot reads on Linux instead.
XDG_DATA_HOME="$USER_DATA" timeout "${CHECK_TIMEOUT:-300}" "$GODOT" --headless --path . \
  res://tests/download_checks.tscn -- --catalog "$CATALOG_URL" \
  > "$TMP/checks.log" 2>&1
code=$?
cat "$TMP/checks.log"

echo
echo "--- fixture server ---"
tail -n 15 "$TMP/server.log"
echo
if [ $code -eq 0 ]; then
  echo "DOWNLOAD SMOKE OK"
  exit 0
fi

echo "DOWNLOAD SMOKE FAILED (exit=$code)"
echo "logs kept in $TMP"
exit 1