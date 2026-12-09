#!/usr/bin/env bash
# Exports the iOS preset (export_presets.cfg, preset "iOS") into build/ios/ as an Xcode project, and
# on macOS compiles that project for the iOS simulator without signing. The unsigned simulator build is
# what proves the export path on a machine with no Apple account; an app on a phone or an .ipa needs the
# real App Store team id, a signing identity and a provisioning profile (OI-01, OI-04) and is done in
# Xcode or fastlane, not here.
#
# The export half runs anywhere Godot runs - it is the xcodebuild half that needs macOS. Running this
# on a laptop is still worth it: it checks the preset, the templates and the plist keys the
# permissions screen promises (Permissions -> Info.plist), and leaves the project in build/ios/.
#
# Prerequisites: the 4.6.3.stable export templates (ios.zip inside them), and macOS + Xcode for the
# compile. See docs/ops/running_locally.md and .github/workflows/ios.yml.
#
# Exit code is non-zero if the headless checks fail, the export fails or the compile fails.
set -uo pipefail

cd "$(dirname "$0")/.."

GODOT="${GODOT:-godot}"
IOS_DIR="${IOS_DIR:-build/ios}"
# The export path's file part names every file in the project. Godot's own advice is to avoid spaces
# here; ".project" is the suffix that marks this export as an Xcode project rather than a binary.
IOS_NAME="${IOS_NAME:-escape-tours.xcode}"
IOS_CONFIGURATION="${IOS_CONFIGURATION:-Debug}"
# Where Godot keeps installed export templates. macOS does not use XDG_DATA_HOME: the editor data
# directory there is ~/Library/Application Support/Godot, so a templates directory symlinked into
# ~/.local/share is invisible to a macOS export and the export answers "export templates are missing".
TEMPLATES="${GODOT_EXPORT_TEMPLATES_DIR:-}"
if [ -z "$TEMPLATES" ]; then
	if [ "$(uname -s)" = "Darwin" ]; then
		TEMPLATES="$HOME/Library/Application Support/Godot/export_templates"
	else
		TEMPLATES="${XDG_DATA_HOME:-$HOME/.local/share}/godot/export_templates"
	fi
fi

# macOS ships no `timeout`; a Homebrew coreutils provides it as `gtimeout`, and without either the
# export simply runs unbounded rather than the script failing on a Mac.
TIMEOUT_CMD=""
if command -v timeout > /dev/null 2>&1; then
	TIMEOUT_CMD="timeout"
elif command -v gtimeout > /dev/null 2>&1; then
	TIMEOUT_CMD="gtimeout"
fi
run_timed() {
	local seconds="$1"
	shift
	if [ -n "$TIMEOUT_CMD" ]; then
		"$TIMEOUT_CMD" "$seconds" "$@"
	else
		"$@"
	fi
}

if ! command -v "$GODOT" > /dev/null 2>&1 && [ ! -x "$GODOT" ]; then
	echo "godot not found; set GODOT=/path/to/godot" >&2
	exit 1
fi
if [ ! -d "$TEMPLATES" ]; then
	echo "no export template directory at: $TEMPLATES" >&2
	echo "Install them from the editor: Project -> Manage Export Templates -> Download and Install," >&2
	echo "or point GODOT_EXPORT_TEMPLATES_DIR at a directory that holds <version>/ios.zip." >&2
	if [ "$(uname -s)" != "Darwin" ] && [ -n "${XDG_DATA_HOME:-}" ]; then
		echo "XDG_DATA_HOME=${XDG_DATA_HOME} is set, and it is what this looked at. A checks run or an" >&2
		echo "earlier terminal can leave it pointing at a temporary directory; run it as:" >&2
		echo "  env -u XDG_DATA_HOME tools/build_ios.sh" >&2
	fi
	exit 1
fi
if [ -z "${TEMPLATE_VERSION:-}" ]; then
	TEMPLATE_VERSION=$(ls -1 "$TEMPLATES" 2>/dev/null | head -1)
fi
TEMPLATE_DIR="$TEMPLATES/$TEMPLATE_VERSION"
if [ ! -f "$TEMPLATE_DIR/ios.zip" ]; then
	echo "no ios.zip in $TEMPLATE_DIR" >&2
	echo "Install the templates from the editor: Project -> Manage Export Templates -> Download and Install." >&2
	exit 1
fi

# Gate: the same headless checks CI runs, because the exported app is the same app those checks run on.
# SKIP_CHECKS=1 skips it - .github/workflows/ios.yml runs the suite in the Linux job first and must not
# pay for it again on an Apple runner.
if [ "${SKIP_CHECKS:-0}" != "1" ]; then
	if ! tools/run_checks.sh; then
		echo "headless checks failed; not exporting" >&2
		exit 1
	fi
else
	# run_checks.sh imports the project before it runs anything, and an export packs imported assets, so
	# skipping the checks without importing can leave the export with assets it never imported. The
	# import pass is tolerant for the same reason it is there: a missing optional asset is not a reason
	# to stop, and the export reports what it cannot pack.
	echo "== import =="
	run_timed "${IMPORT_TIMEOUT:-300}" "$GODOT" --headless --path . --import || true
fi

# The exported folder is a build output: Godot refuses to write into a directory that does not exist,
# and a half-finished export left behind is not a starting point.
rm -rf "$IOS_DIR"
mkdir -p "$IOS_DIR"
# Print the directory the engine will read, because "export templates are missing" on a runner is a
# path problem 9 times out of 10 and the log should say which path was tried.
echo "== templates: $TEMPLATE_DIR =="
echo "== export-debug iOS -> $IOS_DIR/$IOS_NAME.xcodeproj =="
run_timed "${EXPORT_TIMEOUT:-900}" "$GODOT" --headless --path . --export-debug "iOS" "$IOS_DIR/$IOS_NAME.project"
code=$?
if [ $code -ne 0 ] || [ ! -d "$IOS_DIR/$IOS_NAME.xcodeproj" ]; then
	echo "iOS export failed with exit code $code" >&2
	echo "engine: $GODOT" >&2
	echo "templates dir contents:" >&2
	ls -l "$TEMPLATE_DIR" 2>&1 | sed 's/^/  /' >&2
	echo "export output:" >&2
	ls -l "$IOS_DIR" 2>&1 | sed 's/^/  /' >&2
	exit 1
fi
if [ ! -f "$IOS_DIR/$IOS_NAME.pck" ]; then
	echo "iOS export produced no $IOS_NAME.pck; the app bundle would ship without the game" >&2
	exit 1
fi
# The same lesson as android/build: an exported tree inside res:// gets scanned and imported by the
# editor, and a .import sidecar next to a plist or an xcframework is noise at best.
if [ ! -f "$IOS_DIR/.gdignore" ]; then
	printf '\n' > "$IOS_DIR/.gdignore"
fi

echo "exported $IOS_DIR/$IOS_NAME.xcodeproj ($(du -sh "$IOS_DIR" | cut -f1))"

if [ "$(uname -s)" != "Darwin" ]; then
	echo
	echo "not macOS: stopping at the Xcode project. The compile needs macOS with Xcode -"
	echo "CI does it on an Apple runner (.github/workflows/ios.yml)."
	exit 0
fi

if ! command -v xcodebuild > /dev/null 2>&1; then
	echo "xcodebuild not found; install Xcode (command line tools are not enough)" >&2
	exit 1
fi

# Unsigned, for the simulator, with the scheme Godot exported. CODE_SIGNING_ALLOWED=NO is what lets a
# machine without a signing identity or a provisioning profile still compile the app; the preset's
# application/app_store_team_id placeholder only ever reaches export_options.plist, which is the
# archive step's file and is not consulted here.
#
# The architecture is taken from the exported framework, not assumed. Godot 4.6.3's iOS simulator slice
# is named ios-arm64_x86_64-simulator and its Info.plist lists arm64 and x86_64, but the libgodot.a inside
# it carries x86_64 object members only - verified against the shipped ios.zip and against the framework
# this repo exports: 2158 members named *.ios.template_debug.x86_64.simulator.o, none for arm64. Linking
# arm64 against that archive yields "found architecture 'x86_64', required architecture 'arm64'" for every
# member and then "Undefined symbols for architecture arm64: _main" (run 48366564232, exit 65). IOS_ARCH
# overrides the choice.
sim_lib="$IOS_DIR/$IOS_NAME.xcframework/ios-arm64_x86_64-simulator/libgodot.a"
# One pass over the ~200 MB archive counts the object members by the architecture token in their name.
# That count is both the decision and the evidence, so it is printed: if the link still fails, the failure
# annotation carries what the archive holds instead of only what Xcode complained about.
sim_members=""
if [ -f "$sim_lib" ]; then
	sim_members=$(strings -n 8 "$sim_lib" 2>/dev/null | grep -o '\.[a-z0-9_]*\.simulator\.o' | sort | uniq -c | tr '\n' ' ' | head -c 200)
fi
if [ -z "${IOS_ARCH:-}" ]; then
	case "$sim_members" in
		*".arm64.simulator.o"*) IOS_ARCH=arm64 ;;
		*) IOS_ARCH=x86_64 ;;
	esac
fi
echo "== simulator archive: ${sim_members:-no libgodot.a at $sim_lib} =="
echo "== linking $IOS_ARCH =="

echo "== xcodebuild $IOS_NAME.xcodeproj ($IOS_CONFIGURATION, iphonesimulator, $IOS_ARCH, unsigned) =="
rm -rf build/ios-derived
# No -destination: on Xcode 16.4 a simulator destination implies an architecture and refuses the build
# outright when -arch is also given ("destination implies architecture, architecture must not also be
# specified", exit 70). -sdk plus -arch plus ONLY_ACTIVE_ARCH=NO names the architecture explicitly, which
# is the point - the project's own ARCHS is arm64, and the exported archive this links against is not.
run_timed "${XCODEBUILD_TIMEOUT:-2400}" xcodebuild \
	-project "$IOS_DIR/$IOS_NAME.xcodeproj" \
	-scheme "$IOS_NAME" \
	-configuration "$IOS_CONFIGURATION" \
	-sdk iphonesimulator \
	-arch "$IOS_ARCH" \
	-derivedDataPath build/ios-derived \
	ONLY_ACTIVE_ARCH=NO \
	CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= DEVELOPMENT_TEAM= \
	build
code=$?
if [ $code -ne 0 ]; then
	echo "xcodebuild failed with exit code $code" >&2
	exit 1
fi

app=$(find build/ios-derived -maxdepth 6 -name '*.app' -type d | head -1)
echo
echo "built ${app:-an iOS simulator app under build/ios-derived}"
echo "run it with: xcrun simctl install booted '${app:-<app>}' && xcrun simctl launch booted app.escapetours"