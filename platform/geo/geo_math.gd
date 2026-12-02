class_name GeoMath
extends RefCounted
## Distance/bearing maths used to turn a GPS reading into a gameplay answer.
##
## Everything here is pure maths with no engine singletons involved, which is why the
## unit tests (tests/unit/test_geo_math.gd) can pin the behaviour of clue gating
## without touching any device API.

const EARTH_RADIUS_M := 6371008.8


## Great-circle distance in metres between two WGS84 coordinates.
static func distance_m(from_lat: float, from_lon: float, to_lat: float, to_lon: float) -> float:
	var d_lat := _to_rad(to_lat - from_lat)
	var d_lon := _to_rad(to_lon - from_lon)
	var a := sin(d_lat * 0.5) * sin(d_lat * 0.5) \
		+ cos(_to_rad(from_lat)) * cos(_to_rad(to_lat)) * sin(d_lon * 0.5) * sin(d_lon * 0.5)
	return EARTH_RADIUS_M * 2.0 * atan2(sqrt(a), sqrt(maxf(0.0, 1.0 - a)))


## Initial bearing from one coordinate to the other, degrees clockwise from north (0..360).
static func bearing_deg(from_lat: float, from_lon: float, to_lat: float, to_lon: float) -> float:
	var d_lon := _to_rad(to_lon - from_lon)
	var y := sin(d_lon) * cos(_to_rad(to_lat))
	var x := cos(_to_rad(from_lat)) * sin(_to_rad(to_lat)) \
		- sin(_to_rad(from_lat)) * cos(_to_rad(to_lat)) * cos(d_lon)
	return wrap_deg(_to_deg(atan2(y, x)))


## Angle the player must turn from their current heading to face a target, -180..180.
static func turn_from(heading: float, target_bearing: float) -> float:
	var delta := fmod(target_bearing - heading + 540.0, 360.0) - 180.0
	return delta


static func wrap_deg(deg: float) -> float:
	return fmod(deg + 360.0, 360.0)


## Human readable distance for the UI ("120 m", "1.4 km").
static func format_distance(meters: float) -> String:
	if meters < 0.0:
		return "unknown"
	if meters < 950.0:
		return "%d m" % int(round(meters))
	return "%.1f km" % (meters / 1000.0)


## Sanity guard used by the relay server's rate limiting and by hint gating:
## a player cannot plausibly move faster than this between two pings.
static func plausible_max_speed_m_per_s() -> float:
	return 25.0


static func _to_rad(deg: float) -> float:
	return deg * PI / 180.0


static func _to_deg(rad: float) -> float:
	return rad * 180.0 / PI