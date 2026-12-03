class_name PermissionFlow
extends RefCounted
## Maps gameplay capabilities onto the permissions that must be declared and granted.
##
## Declaring permissions lives in the platform layer, not in story JSON. A story only
## says which capability it needs (`manifest.json -> "required_sensors"`), and this
## class answers: what must be declared at build time, and what to tell the player.
##
## `label_key` and `rationale_key` are `l10n/ui.csv` rows, not story text ids: the sentence is the app
## explaining its own request, and it has to be on screen before the OS prompt is - which is what
## `ui/screens/permissions.gd` does (ADR-0018, OI-03).
##
## Android: permissions are declared in the AndroidManifest used by the gradle build
## (enabled with Export preset -> Gradle Build -> Use Gradle Build), and requested at
## runtime through a plugin or JavaClassWrapper + the AndroidRuntime plugin.
## iOS: usage-description keys are injected by the plugin's `.gdip` file `[plist]`
## section, which is why iOS plugins must live under res://ios/plugins/.

const PERMISSIONS: Dictionary = {
	"location": {
		"capability": "gps",
		"android": ["android.permission.ACCESS_FINE_LOCATION", "android.permission.ACCESS_COARSE_LOCATION"],
		"ios_plist": ["NSLocationWhenInUseUsageDescription"],
		"label_key": "PERMISSION_LOCATION",
		"rationale_key": "PERMISSION_LOCATION_RATIONALE",
	},
	"camera": {
		"capability": "camera",
		"android": ["android.permission.CAMERA"],
		"ios_plist": ["NSCameraUsageDescription"],
		"label_key": "PERMISSION_CAMERA",
		"rationale_key": "PERMISSION_CAMERA_RATIONALE",
	},
	"activity": {
		"capability": "steps",
		"android": ["android.permission.ACTIVITY_RECOGNITION"],
		"ios_plist": [],
		"label_key": "PERMISSION_ACTIVITY",
		"rationale_key": "PERMISSION_ACTIVITY_RATIONALE",
	},
}


static func capability_for(permission: String) -> String:
	var entry: Dictionary = PERMISSIONS.get(permission, {})
	return String(entry.get("capability", ""))


static func permission_for_capability(capability: String) -> String:
	for permission: String in PERMISSIONS:
		if String(PERMISSIONS[permission]["capability"]) == capability:
			return permission
	return ""


static func rationale_key(permission: String) -> String:
	var entry: Dictionary = PERMISSIONS.get(permission, {})
	return String(entry.get("rationale_key", ""))


static func label_key(permission: String) -> String:
	var entry: Dictionary = PERMISSIONS.get(permission, {})
	return String(entry.get("label_key", ""))


## The rows a screen renders for a story: what it needs, what this phone's OS has already said about it,
## and the key of the sentence that says what it is for. A rationale is a UI row and not a story text id,
## because it is the app explaining its own request rather than the story speaking (OI-03).
static func rows_for_manifest(manifest: Dictionary) -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	for permission: String in permissions_for_manifest(manifest):
		var entry: Dictionary = PERMISSIONS.get(permission, {})
		var capability := String(entry.get("capability", ""))
		rows.append({
			"permission": permission,
			"capability": capability,
			"label_key": label_key(permission),
			"rationale_key": rationale_key(permission),
			"state": Sensors.permission_state(capability),
		})
	return rows


## The part of that list that would otherwise produce an OS prompt with nothing in front of it: a
## permission this story needs and this phone has never been asked for (OI-03).
static func unasked_rows(manifest: Dictionary) -> Array[Dictionary]:
	var pending: Array[Dictionary] = []
	for row: Dictionary in rows_for_manifest(manifest):
		if int(row["state"]) == SensorProvider.Permission.UNDETERMINED:
			pending.append(row)
	return pending


static func status_key(state: int) -> String:
	if state == SensorProvider.Permission.GRANTED:
		return "PERMISSION_STATUS_GRANTED"
	if state == SensorProvider.Permission.DENIED:
		return "PERMISSION_STATUS_DENIED"
	if state == SensorProvider.Permission.UNDETERMINED:
		return "PERMISSION_STATUS_NOT_ASKED"
	return "PERMISSION_STATUS_UNSUPPORTED"


## The same state in the words a player would be shown, for a log line that a developer reads.
static func status_text(state: int) -> String:
	return TranslationServer.tr(status_key(state))


## Whether there is anything left to ask this phone for. A refusal is worth asking about again from
## Settings - on some devices only to be refused again, which is why that row says where to change it.
static func may_be_asked(state: int) -> bool:
	return state == SensorProvider.Permission.UNDETERMINED or state == SensorProvider.Permission.DENIED


static func android_permissions_for(permissions: Array) -> PackedStringArray:
	var result: PackedStringArray = []
	for permission: String in permissions:
		var entry: Dictionary = PERMISSIONS.get(permission, {})
		for declared: String in entry.get("android", []):
			if not result.has(declared):
				result.append(declared)
	return result


static func ios_plist_keys_for(permissions: Array) -> PackedStringArray:
	var result: PackedStringArray = []
	for permission: String in permissions:
		var entry: Dictionary = PERMISSIONS.get(permission, {})
		for key: String in entry.get("ios_plist", []):
			if not result.has(key):
				result.append(key)
	return result


## Reads a story manifest and returns the permission ids that story needs, so the
## permission prompts can be asked once up front instead of mid-clue.
static func permissions_for_manifest(manifest: Dictionary) -> PackedStringArray:
	var needed: PackedStringArray = []
	for sensor: String in manifest.get("required_sensors", []):
		var permission := permission_for_capability(String(sensor))
		if not permission.is_empty() and not needed.has(permission):
			needed.append(permission)
	for permission: String in manifest.get("required_permissions", []):
		if PERMISSIONS.has(String(permission)) and not needed.has(String(permission)):
			needed.append(String(permission))
	return needed