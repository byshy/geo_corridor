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

  /// The key of fence [key] of the route at [route], when several are followed.
  static String ofRoute(int route, String key) => '${route}_$key';

  /// The reverse of [ofRoute]. A key without a route belongs to the only one.
  static (int route, String key) split(String key) {
    final at = key.indexOf('_');
    return at < 0
        ? (0, key)
        : (int.parse(key.substring(0, at)), key.substring(at + 1));
  }
}
