#!/usr/bin/env bash
# The device half of OI-33: ask the phone what its screen and its keyboard actually are, in the
# same design-pixel numbers `ui/widgets/screen_base.gd` compares against.
#
# The fix scrolls a focused field above the on-screen keyboard. On the phone this was reported from
# it has to do that without the engine's help - `DisplayServer.virtual_keyboard_get_height()` answers
# 0 and the window never resizes - so the code assumes a fraction of the viewport height. This script
# measures the two things that assumption rests on: the viewport Godot will actually lay out into,
# and how tall the IME really is.
#
#   tools/device_keyboard_check.sh                            a phone on USB, or adb connect'ed
#   tools/device_keyboard_check.sh --math-only --size 1080x2400
#                                                             no adb, no device: the geometry only
#   tools/device_keyboard_check.sh --size 1440x3120           the same for another phone shape
#   tools/device_keyboard_check.sh --skip-ime                 device facts, without the interactive
#                                                             keyboard measurement
#   ADB="adb -s emulator-5554" tools/device_keyboard_check.sh
#   ADB_PACKAGE=other.name tools/device_keyboard_check.sh
#
# Nothing is written to the phone and nothing is installed. Dumps land in tmp/device/ (gitignored).
# The APK itself is built by tools/build_android.sh, which finds the same user-local JDK 17
# ($HOME/opt/jdk17) and Android SDK ($HOME/android-sdk) this script uses through ADB=
# ($HOME/android-sdk/platform-tools/adb); see docs/ops/running_locally.md for the export path.

set -uo pipefail
# Numbers in this script are read by a human comparing them against code, so they print with a
# point as the decimal separator whatever the machine's locale is.
export LC_ALL=C

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
OUT="$ROOT/tmp/device"
ADB=${ADB:-adb}
# adb is not on a plain shell's PATH here: it lives in the same user-local SDK tools/build_android.sh
# uses. Find it there rather than telling the developer to install it again.
if ! command -v "$ADB" > /dev/null 2>&1 && [ -x "$HOME/android-sdk/platform-tools/adb" ]; then
	ADB="$HOME/android-sdk/platform-tools/adb"
fi
ADB_PACKAGE=${ADB_PACKAGE:-app.escapetours}
math_only=false
skip_ime=false
size_arg=""

while [ $# -gt 0 ]; do
	case "$1" in
		--math-only) math_only=true ;;
		--skip-ime) skip_ime=true ;;
		--size)
			if [ $# -lt 2 ]; then echo "--size wants WxH, e.g. --size 1080x2400" >&2; exit 2; fi
			size_arg=$2
			shift
			;;
		--package)
			if [ $# -lt 2 ]; then echo "--package wants a package name" >&2; exit 2; fi
			ADB_PACKAGE=$2
			shift
			;;
		-h|--help) sed -n '2,26p' "${BASH_SOURCE[0]}"; exit 0 ;;
		*) echo "unknown argument: $1 (--help for usage)" >&2; exit 2 ;;
	esac
	shift
done

# A bad --size is a bad argument whatever else this script can reach, so it is checked before adb.
if [ -n "$size_arg" ] && ! [[ $size_arg =~ ^[0-9]+x[0-9]+$ ]]; then
	echo "--size wants WxH, e.g. --size 1080x2400" >&2
	exit 2
fi

# The size Godot scales the canvas from, and the fallback the fix assumes. Both are read from the
# project rather than copied into here, so this script cannot drift from the code it is checking.
base_width=$(sed -n 's|^window/size/viewport_width=\([0-9]*\).*|\1|p' "$ROOT/project.godot" | head -1)
base_height=$(sed -n 's|^window/size/viewport_height=\([0-9]*\).*|\1|p' "$ROOT/project.godot" | head -1)
fallback_fraction=$(sed -n 's|^const KEYBOARD_FALLBACK_FRACTION := \([0-9.]*\).*|\1|p' \
	"$ROOT/ui/widgets/screen_base.gd" | head -1)
fallback_floor=$(sed -n 's|^const KEYBOARD_FALLBACK_MIN_HEIGHT := \([0-9]*\).*|\1|p' \
	"$ROOT/ui/widgets/screen_base.gd" | head -1)

if [ -z "$base_width" ] || [ -z "$base_height" ]; then
	echo "could not read display/window/size/viewport_* from $ROOT/project.godot" >&2
	exit 1
fi
if [ -z "$fallback_fraction" ] || [ -z "$fallback_floor" ]; then
	echo "could not read KEYBOARD_FALLBACK_* from $ROOT/ui/widgets/screen_base.gd" >&2
	exit 1
fi

report_geometry() {
	awk -v w="$1" -v h="$2" -v bw="$base_width" -v bh="$base_height" \
		-v frac="$fallback_fraction" -v floor="$fallback_floor" 'BEGIN {
		scale = (w / bw < h / bh) ? w / bw : h / bh
		design_w = w / scale
		design_h = h / scale
		assumed = frac * design_h
		if (assumed < floor) assumed = floor
		line = design_h - assumed
		printf "  physical screen    : %dx%d px\n", w, h
		printf "  canvas scale       : %.4f  (min(%d/%d, %d/%d), stretch aspect=expand)\n", \
			scale, w, bw, h, bh
		printf "  design viewport    : %.0f x %.0f design px\n", design_w, design_h
		printf "  the fix assumes    : %.0f design px of it covered (%.0f device px)\n", \
			assumed, assumed * scale
		printf "  so a field must be above y = %.0f design px (%.0f device px from the top)\n", \
			line, line * scale
	}'
}

measure_ime() {
	awk -v h="$screen_h" -v scale="$scale" -v frac="$fallback_fraction" -v design_h="$design_h" '
		/ime-candidate/ {
			top = $0
			gsub(/.*top=/, "", top)
			gsub(/[^0-9].*/, "", top)
			height = h - top
			design = height / scale
			printf "  IME window top     : %d device px -> keyboard %.0f device px = %.0f design px\n", \
				top, height, design
			printf "                     : %.1f%% of the screen, the fix assumes %.0f%%\n", \
				100 * height / h, 100 * frac
		}'
}

# --- the device half ----------------------------------------------------------------------------

adb_shell() { $ADB shell "$@" 2>&1; }

if [ "$math_only" = true ]; then
	size=${size_arg:-${base_width}x${base_height}}
	if ! [[ $size =~ ^[0-9]+x[0-9]+$ ]]; then echo "--size wants WxH, e.g. 1080x2400" >&2; exit 2; fi
	echo "geometry for a ${size} screen, no device involved"
	report_geometry "${size%x*}" "${size#*x}"
	exit 0
fi

if ! command -v "${ADB%% *}" >/dev/null 2>&1; then
	echo "adb not found (looked for '${ADB%% *}')." >&2
	echo "Install it (Debian/Ubuntu: sudo apt install adb) or point ADB= at a platform-tools/adb." >&2
	echo "The geometry half can still run without it: --math-only --size 1080x2400" >&2
	exit 1
fi

mkdir -p "$OUT"

if [ "$($ADB devices | tail -n +2 | grep -c '[[:space:]]device$')" -eq 0 ]; then
	echo "no device in 'adb devices'. Plug the phone in and accept the prompt on it, or pair it over" >&2
	echo "the network: Settings -> Developer options -> Wireless debugging -> Pair device with pairing" >&2
	echo "code, then 'adb pair <ip>:<port>' and 'adb connect <ip>:<port>'." >&2
	$ADB devices
	exit 1
fi

echo "device facts"
echo "  model              : $(adb_shell getprop ro.product.model | tr -d '\r\n')"
echo "  android            : $(adb_shell getprop ro.build.version.release | tr -d '\r\n') (sdk $(adb_shell getprop ro.build.version.sdk | tr -d '\r\n'))"
wm_size=$(adb_shell wm size | tr -d '\r')
wm_density=$(adb_shell wm density | tr -d '\r')
echo "  wm size            : $(echo "$wm_size" | tr '\n' ' ')"
echo "  wm density         : $(echo "$wm_density" | tr '\n' ' ')"

size_line=$(echo "$wm_size" | sed -n 's/^Override size: \([0-9]*x[0-9]*\).*/\1/p')
[ -z "$size_line" ] && size_line=$(echo "$wm_size" | sed -n 's/^Physical size: \([0-9]*x[0-9]*\).*/\1/p')
[ -n "$size_arg" ] && size_line=$size_arg
if ! [[ ${size_line:-} =~ ^[0-9]+x[0-9]+$ ]]; then
	echo "  could not read a size from 'wm size'; pass --size WxH" >&2
	exit 1
fi
report_geometry "${size_line%x*}" "${size_line#*x}"
screen_w=${size_line%x*}
screen_h=${size_line#*x}
read -r scale design_w design_h <<< "$(awk -v w="$screen_w" -v h="$screen_h" -v bw="$base_width" \
	-v bh="$base_height" 'BEGIN { s = (w / bw < h / bh) ? w / bw : h / bh; printf "%.6f %.0f %.0f", s, w / s, h / s }')"

echo
echo "installed package: $ADB_PACKAGE"
pkg=$(adb_shell dumpsys package "$ADB_PACKAGE")
if [ -z "$(echo "$pkg" | grep -E 'versionName|targetSdk' | head -1)" ]; then
	echo "  not installed on this device. Build and install first (tools/build_android.sh, then" >&2
	echo "  'adb install -r build/android-debug.apk'); the keyboard facts below still work without it."
else
	echo "$pkg" | grep -E 'versionName|versionCode|minSdk|targetSdk' | sed 's/^ */  /' | head -8
	target=$(echo "$pkg" | sed -n 's/.*targetSdk=\([0-9]*\).*/\1/p' | head -1)
	if [ -n "$target" ] && [ "$target" -ge 35 ]; then
		echo "  targetSdk $target is 35+, where Android 15+ enforces edge-to-edge and the manifest's" >&2
		echo "  adjustResize is a no-op (OI-33). Re-export with gradle_build/target_sdk=34 before" >&2
		echo "  reading anything into the keyboard numbers below."
	fi
fi

if [ "$skip_ime" = true ]; then
	echo
	echo "keyboard measurement skipped (--skip-ime). Dumps left in $OUT."
	exit 0
fi

snap() {
	adb_shell "dumpsys input_method" > "$OUT/$1-input_method.txt"
	adb_shell "dumpsys window windows" > "$OUT/$1-windows.txt"
	adb_shell "dumpsys window displays" > "$OUT/$1-displays.txt"
}

snap ime-closed
echo
echo "On the phone now: open Escape Tours, go to Settings, tap the relay field and type one letter so"
echo "the keyboard is up. Then press Enter here. (If the installed build is the pre-fix APK, that is"
echo "the screen this issue is about - take the screenshot anyway.)"
read -r _
snap ime-open
$ADB exec-out screencap -p > "$OUT/ime-open.png" 2>/dev/null

echo
echo "keyboard geometry"
echo "  input_method       : $(adb_shell dumpsys input_method | grep -oE 'mInputShown=[a-z]+|mIsInputViewShown=[a-z]+|mImeWindowStatus=[0-9]+' | sort -u | tr '\n' ' ')"
echo "  windows that moved between the two snapshots:"
diff -u "$OUT/ime-closed-windows.txt" "$OUT/ime-open-windows.txt" \
	| grep -E '^[+-].*(frame=\[|mFrame|Frame:)' | head -30 | sed 's/^ */  /'
echo "  windows whose bottom is the bottom of the screen (the IME is one of these):"
grep -oE 'frame=\[[-0-9]+,[-0-9]+\]\[[-0-9]+,[-0-9]+\]' "$OUT/ime-open-windows.txt" | sort -u \
	| while read -r frame; do
		top=$(echo "$frame" | sed -n 's/^frame=\[[-0-9]*,\([-0-9]*\)\]\[[-0-9]*,\([-0-9]*\)\]$/\1/p')
		bottom=$(echo "$frame" | sed -n 's/^frame=\[[-0-9]*,\([-0-9]*\)\]\[[-0-9]*,\([-0-9]*\)\]$/\2/p')
		if [ -n "$top" ] && [ "$top" -gt 0 ] && [ "$bottom" -ge "$screen_h" ]; then
			echo "ime-candidate top=$top $frame"
		fi
	done | measure_ime

echo
echo "files, for looking at by hand or pasting back:"
echo "  $OUT/ime-closed-windows.txt"
echo "  $OUT/ime-open-windows.txt"
echo "  $OUT/ime-open-input_method.txt"
[ -s "$OUT/ime-open.png" ] && echo "  $OUT/ime-open.png"
echo
printf 'What to compare: the keyboard in design px above against the %s design px ScreenBase assumes\n' \
	"$(awk -v dh="$design_h" -v f="$fallback_fraction" -v fl="$fallback_floor" 'BEGIN { a = f * dh; if (a < fl) a = fl; printf "%.0f", a }')"
echo "If the phone's keyboard is taller, KEYBOARD_FALLBACK_FRACTION or KEYBOARD_FALLBACK_MIN_HEIGHT"
echo "in ui/widgets/screen_base.gd is the knob; the scroll itself needs the headroom spacer, which is"
echo "what tests/ui_checks.gd::_check_keyboard_scrolls_the_focused_field_above_it() proves."

