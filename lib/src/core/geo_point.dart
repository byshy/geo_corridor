import 'dart:math' as math;

/// A position in degrees (WGS84).
class GeoPoint {
  const GeoPoint(this.latitude, this.longitude);

  final double latitude;
  final double longitude;

  static const _metersPerDegree = 111194.92664455873;

  bool get isValid =>
      latitude.isFinite &&
      longitude.isFinite &&
      latitude.abs() <= 90 &&
      longitude.abs() <= 180;

  /// Great-circle distance in meters.
  double distanceTo(GeoPoint other) {
    final lat1 = _radians(latitude);
    final lat2 = _radians(other.latitude);
    final sinLat = math.sin((lat2 - lat1) / 2);
    final sinLng = math.sin(_radians(other.longitude - longitude) / 2);
    final h =
        sinLat * sinLat + math.cos(lat1) * math.cos(lat2) * sinLng * sinLng;
    return 2 * 6371000 * math.asin(math.sqrt(math.min(1, h)));
  }

  /// Meters east and north of this point, on a plane touching it here. Good
  /// for the distances between a device and a nearby route.
  (double east, double north) offsetTo(GeoPoint other) {
    var lng = other.longitude - longitude;
    if (lng > 180) lng -= 360;
    if (lng < -180) lng += 360;
    return (
      lng * _metersPerDegree * math.cos(_radians(latitude)),
      (other.latitude - latitude) * _metersPerDegree,
    );
  }

  /// The point at [fraction] (0 to 1) of the way to [other].
  GeoPoint interpolate(GeoPoint other, double fraction) {
    var lng = other.longitude - longitude;
    if (lng > 180) lng -= 360;
    if (lng < -180) lng += 360;
    var result = longitude + lng * fraction;
    if (result > 180) result -= 360;
    if (result < -180) result += 360;
    return GeoPoint(latitude + (other.latitude - latitude) * fraction, result);
  }

  static double _radians(double degrees) => degrees * math.pi / 180;

  @override
  bool operator ==(Object other) =>
      other is GeoPoint &&
      other.latitude == latitude &&
      other.longitude == longitude;

  @override
  int get hashCode => Object.hash(latitude, longitude);

  @override
  String toString() => 'GeoPoint($latitude, $longitude)';
}

/// A location fix of the device, from any source.
class LocationFix {
  const LocationFix({
    required this.point,
    required this.timestamp,
    this.accuracyMeters,
  });

  final GeoPoint point;

  /// When the fix was taken. Fixes older than the last one used are ignored.
  final DateTime timestamp;

  /// Horizontal accuracy radius, or null when unknown.
  final double? accuracyMeters;
}
