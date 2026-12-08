#!/usr/bin/env bash
# Builds the debug Android APK (export_presets.cfg, preset "Android") and leaves it at
# build/android-debug.apk. Debug builds are signed with the debug keystore Godot generates on
# first export and install with `adb install -r build/android-debug.apk`.
#
# Prerequisites (all user-local, no root): JDK 17, the Android SDK (platform-tools + build-tools),
# and the 4.6.3.stable export templates. See docs/ops/running_locally.md.
#
# Background it detached - `nohup setsid tools/build_android.sh < /dev/null > log 2>&1 &` - if you
# want to do something else while it runs. A plain background job in an interactive shell is
# SIGTTIN-stopped as soon as gradlew touches stdin, and Godot then waits for a stopped process
# forever: the export looks like a hang with no output at all.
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

# The export preset sets gradle_build/use_gradle_build=true, so the engine does not patch the
# prebuilt template APK: it runs android/build/gradlew assembleStandardDebug against this JDK and
# SDK. That needs the Android build template installed in the project - the editor does it as
# Project -> Install Android Build Template, and a headless export cannot ask for it. Three things
# decide whether it works, and each missing one has its own failure message:
#
#   android/.build_version   its first line must equal the export templates' version, or the export
#                           stops with "no version info for it exists" or "Android build version
#                           mismatch: Template installed: ... / Requested version: ...".
#   android/build/.gdignore  an empty file. Without it the editor scans the gradle project as game
#                           files, imports the icons it copied into android/build/res/mipmap*/ and
#                           leaves .import sidecars there, and AAPT2 then fails the build with
#                           "The file name must end with .xml or .png".
#   android/build/           the unzipped android_source.zip from the export templates.
TEMPLATES="${XDG_DATA_HOME:-$HOME/.local/share}/godot/export_templates"
if [ ! -d "$TEMPLATES" ] && [ -d "$HOME/.local/share/godot/export_templates" ]; then
	echo "XDG_DATA_HOME=${XDG_DATA_HOME:-} has no export templates; Godot looks for them there." >&2
	echo "A checks run or an earlier terminal can leave it pointing at a temp directory." >&2
	echo "Run this as: env -u XDG_DATA_HOME tools/build_android.sh" >&2
	exit 1
fi
if [ -z "${TEMPLATE_VERSION:-}" ]; then
	TEMPLATE_VERSION=$(ls -1 "$TEMPLATES" 2>/dev/null | head -1)
fi
TEMPLATE_DIR="$TEMPLATES/$TEMPLATE_VERSION"
if [ ! -f "$TEMPLATE_DIR/version.txt" ] || [ ! -f "$TEMPLATE_DIR/android_source.zip" ]; then
	echo "export templates not found at $TEMPLATE_DIR (needs version.txt and android_source.zip)." >&2
	echo "Install them from the editor: Project -> Manage Export Templates -> Download and Install." >&2
	exit 1
fi
want_version=$(head -1 "$TEMPLATE_DIR/version.txt")
have_version=""
[ -f android/.build_version ] && have_version=$(head -1 android/.build_version)
if [ "$have_version" != "$want_version" ] || [ ! -f android/build/build.gradle ]; then
	echo "== install Android build template ($want_version) -> android/build =="
	rm -rf android/build
	mkdir -p android/build
	if ! (cd android/build && unzip -q "$TEMPLATE_DIR/android_source.zip"); then
		echo "could not unzip $TEMPLATE_DIR/android_source.zip" >&2
		exit 1
	fi
	printf '\n' > android/build/.gdignore
	printf '%s\n' "$want_version" > android/.build_version
fi
# A template installed by hand can still be missing the ignore file, which is the one that keeps
# AAPT2 from being shown the editor's own .import sidecars.
if [ ! -f android/build/.gdignore ]; then
	printf '\n' > android/build/.gdignore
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