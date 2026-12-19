import 'geo_point.dart';

/// A circle to monitor. [key] is unique within one route.
class Fence {
  const Fence(this.key, this.center, this.radiusMeters);

  final String key;
  final GeoPoint center;
  final double radiusMeters;

  @override
  String toString() => 'Fence($key, ${radiusMeters.round()} m)';
}

/// The keys of fences. Route fences are numbered by their place on the route.
abstract final class FenceKey {
  static const arrival = 'end';
  static String route(int index) => '$index';

  /// Around a device that is away from the route. [generation] makes the key
  /// differ from the anchor it replaces.
  static String anchor(int generation) => 'a${generation % 4}';

  static int? routeIndex(String key) => int.tryParse(key);
  static bool isAnchor(String key) => key.startsWith('a');
}
