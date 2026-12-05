#!/usr/bin/env bash
# Runs every headless check: story lint, schema drift lint, engine checks, relay checks, UI
# checks and localisation checks.
# Exit code is non-zero if any of them fail, so this is the CI entry point.
#
# The two suites that need a live process are separate: tools/net_smoke.sh (a relay) and
# tools/download_smoke.sh (a story pack web server).
set -uo pipefail

cd "$(dirname "$0")/.."

GODOT="${GODOT:-godot}"
status=0

# A check that writes user:// (a downloaded story, a save, a probe code) must not touch the
# developer's own profile: these runs get a profile of their own and throw it away. Without this,
# running the checks twice in a row can see a story installed by the previous run.
CHECK_HOME="$(mktemp -d)"
export XDG_DATA_HOME="$CHECK_HOME"
trap 'rm -rf "$CHECK_HOME"' EXIT INT TERM
echo "isolated profile: $XDG_DATA_HOME"

echo "== import =="
"$GODOT" --headless --path . --import || true

for scene in res://tools/story_lint.tscn res://tools/schema_lint.tscn res://tests/engine_checks.tscn res://tests/relay_checks.tscn res://tests/tls_checks.tscn res://tests/ui_checks.tscn res://tests/l10n_checks.tscn; do
	echo
	echo "== $scene =="
	# A scene whose script failed to load leaves Godot idling, so every check is time-boxed.
	timeout "${CHECK_TIMEOUT:-300}" "$GODOT" --headless --path . "$scene"
	code=$?
	if [ $code -ne 0 ]; then
		echo "   $scene failed with exit code $code"
		status=1
	fi
done

echo
if [ $status -eq 0 ]; then
	echo "ALL CHECKS PASSED"
else
	echo "CHECKS FAILED"
fi
exit $status