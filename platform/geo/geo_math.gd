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


## The coordinate reached by travelling `distance_m` from a starting point along `bearing_deg`
## (degrees clockwise from north). Returns Vector2(latitude, longitude) - x is latitude.
##
## This is the inverse of `distance_m`, and both are needed: a debug input that "walks 10 m north"
## by adding 10 to a latitude would move the phone 111 km, and every gate that measures the result
## would read a group that is nowhere near the clue.
static func destination_lat_lon(from_lat: float, from_lon: float, bearing_deg: float, distance_m: float) -> Vector2:
	if distance_m == 0.0:
		return Vector2(from_lat, from_lon)

	var angular := distance_m / EARTH_RADIUS_M
	var bearing := _to_rad(bearing_deg)
	var from_lat_rad := _to_rad(from_lat)
	var from_lon_rad := _to_rad(from_lon)
	var sin_to_lat := sin(from_lat_rad) * cos(angular) + cos(from_lat_rad) * sin(angular) * cos(bearing)
	var to_lat := _to_deg(asin(clampf(sin_to_lat, -1.0, 1.0)))
	var d_lon := atan2(
		sin(bearing) * sin(angular) * cos(from_lat_rad),
		cos(angular) - sin(from_lat_rad) * sin_to_lat
	)
	var to_lon := _to_deg(from_lon_rad + d_lon)

	# Keep the coordinate in the range a reader (and every other function here) expects.
	if to_lon > 180.0:
		to_lon -= 360.0
	elif to_lon < -180.0:
		to_lon += 360.0
	return Vector2(to_lat, to_lon)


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