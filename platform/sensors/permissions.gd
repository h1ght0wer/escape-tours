class_name PermissionFlow
extends RefCounted
## Maps gameplay capabilities onto the permissions that must be declared and granted.
##
## Declaring permissions lives in the platform layer, not in story JSON. A story only
## says which capability it needs (`manifest.json -> "required_sensors"`), and this
## class answers: what must be declared at build time, and what to tell the player.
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
		"rationale_text_id": "permission.location.rationale",
	},
	"camera": {
		"capability": "camera",
		"android": ["android.permission.CAMERA"],
		"ios_plist": ["NSCameraUsageDescription"],
		"rationale_text_id": "permission.camera.rationale",
	},
	"activity": {
		"capability": "steps",
		"android": ["android.permission.ACTIVITY_RECOGNITION"],
		"ios_plist": [],
		"rationale_text_id": "permission.activity.rationale",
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


static func rationale_text_id(permission: String) -> String:
	var entry: Dictionary = PERMISSIONS.get(permission, {})
	return String(entry.get("rationale_text_id", ""))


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