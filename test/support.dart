import 'dart:math' as math;

import 'package:geo_corridor/src/core/fence.dart';
import 'package:geo_corridor/src/core/geo_point.dart';

const origin = GeoPoint(37.42, -122.08);

/// The point [east] and [north] meters from [origin].
GeoPoint at(double east, double north) => GeoPoint(
  origin.latitude + north / 111194.92664455873,
  origin.longitude +
      east / (111194.92664455873 * math.cos(origin.latitude * math.pi / 180)),
);

final epoch = DateTime.utc(2026, 1, 1);

LocationFix fixAt(
  double east,
  double north, {
  int second = 0,
  double? accuracy = 10,
}) => LocationFix(
  point: at(east, north),
  timestamp: epoch.add(Duration(seconds: second)),
  accuracyMeters: accuracy,
);

/// Stands in for the OS: knows which fences are registered and reports
/// crossings for a device that moves, the way Android and iOS do.
class FakeOs {
  final Map<String, Fence> fences = {};
  final Set<String> inside = {};

  /// Crossings since the last call for a device now at [position].
  List<(String key, bool entered)> move(GeoPoint position) {
    final result = <(String, bool)>[];
    for (final fence in fences.values) {
      final isIn = fence.center.distanceTo(position) <= fence.radiusMeters;
      if (isIn && inside.add(fence.key)) result.add((fence.key, true));
      if (!isIn && inside.remove(fence.key)) result.add((fence.key, false));
    }
    return result;
  }

  /// A fence the device is already in is reported by the next [move].
  void sync(List<Fence> wanted) {
    final keys = wanted.map((f) => f.key).toSet();
    fences.removeWhere((key, _) => !keys.contains(key));
    inside.removeWhere((key) => !keys.contains(key));
    for (final fence in wanted) {
      fences.putIfAbsent(fence.key, () => fence);
    }
  }
}
