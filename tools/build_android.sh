#!/usr/bin/env bash
# Builds the debug Android APK (export_presets.cfg, preset "Android") and leaves it at
# build/android-debug.apk. Debug builds are signed with the debug keystore Godot generates on
# first export and install with `adb install -r build/android-debug.apk`.
#
# Prerequisites (all user-local, no root): JDK 17, the Android SDK (platform-tools + build-tools),
# and the 4.6.3.stable export templates. See docs/ops/running_locally.md.
#
# Exit code is non-zero if the headless checks fail or the export fails, so this can gate a release.
set -uo pipefail

cd "$(dirname "$0")/.."

GODOT="${GODOT:-godot}"
JAVA_HOME="${JAVA_HOME:-$HOME/opt/jdk17}"
ANDROID_HOME="${ANDROID_HOME:-$HOME/android-sdk}"
APK="${APK:-build/android-debug.apk}"

export JAVA_HOME ANDROID_HOME
export PATH="$JAVA_HOME/bin:$ANDROID_HOME/platform-tools:$ANDROID_HOME/cmdline-tools/latest/bin:$PATH"

if ! command -v "$GODOT" > /dev/null 2>&1 && [ ! -x "$GODOT" ]; then
	echo "godot not found; set GODOT=/path/to/godot" >&2
	exit 1
fi
if [ ! -x "$JAVA_HOME/bin/java" ]; then
	echo "JDK 17 not found at $JAVA_HOME; extract a Temurin 17 tarball there" >&2
	exit 1
fi
if [ ! -d "$ANDROID_HOME/build-tools" ]; then
	echo "Android SDK not found at $ANDROID_HOME; install platform-tools and build-tools" >&2
	exit 1
fi

# Gate: the same headless checks CI runs. An APK that fails lint is not an APK we ship to a phone.
# SKIP_CHECKS=1 skips the gate - the CI release workflow (.github/workflows/release.yml)
# runs the suite in its own job first and must not pay for it twice. Local runs
# should leave the default alone.
if [ "${SKIP_CHECKS:-0}" != "1" ]; then
	if ! tools/run_checks.sh; then
		echo "headless checks failed; not building" >&2
		exit 1
	fi
fi

mkdir -p "$(dirname "$APK")"
rm -f "$APK"
echo "== export-debug Android -> $APK =="
timeout "${EXPORT_TIMEOUT:-900}" "$GODOT" --headless --path . --export-debug "Android" "$APK"
code=$?
if [ $code -ne 0 ] || [ ! -f "$APK" ]; then
	echo "android export failed with exit code $code" >&2
	exit 1
fi

echo
echo "built $APK ($(du -h "$APK" | cut -f1))"
echo "install with: adb install -r $APK"