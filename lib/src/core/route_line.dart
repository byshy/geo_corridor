import 'dart:math' as math;

import 'geo_point.dart';

/// Where a point lies relative to a route.
class RouteMatch {
  const RouteMatch(this.along, this.offset);

  /// Meters from the start of the route to the matched spot, along the route.
  final double along;

  /// Meters between the point and the matched spot.
  final double offset;

  @override
  String toString() =>
      'RouteMatch(along: ${along.toStringAsFixed(1)}, '
      'offset: ${offset.toStringAsFixed(1)})';
}

/// The route as a line with a distance axis.
class RouteLine {
  RouteLine._(this.points, this._distances);

  /// Consecutive duplicate points are dropped. Throws an [ArgumentError] when
  /// fewer than two different points remain, or a point is not on Earth.
  factory RouteLine(List<GeoPoint> route) {
    final points = <GeoPoint>[];
    final distances = <double>[];
    for (final point in route) {
      if (!point.isValid) {
        throw ArgumentError.value(point, 'route', 'is not a valid position');
      }
      if (points.isEmpty) {
        points.add(point);
        distances.add(0);
        continue;
      }
      final step = points.last.distanceTo(point);
      if (step == 0) continue;
      points.add(point);
      distances.add(distances.last + step);
    }
    if (points.length < 2) {
      throw ArgumentError.value(
        route.length,
        'route',
        'needs at least two different points',
      );
    }
    return RouteLine._(List.unmodifiable(points), distances);
  }

  final List<GeoPoint> points;
  final List<double> _distances;

  double get length => _distances.last;

  GeoPoint get end => points.last;

  /// The index of the segment that contains [along].
  int _segmentAt(double along) {
    var low = 0;
    var high = points.length - 2;
    while (low < high) {
      final middle = (low + high + 1) >> 1;
      if (_distances[middle] <= along) {
        low = middle;
      } else {
        high = middle - 1;
      }
    }
    return low;
  }

  GeoPoint pointAt(double along) {
    final clamped = along.clamp(0.0, length);
    final i = _segmentAt(clamped);
    return points[i].interpolate(
      points[i + 1],
      (clamped - _distances[i]) / (_distances[i + 1] - _distances[i]),
    );
  }

  RouteMatch _matchSegment(int i, GeoPoint point, double from, double to) {
    final start = _distances[i];
    final size = _distances[i + 1] - start;
    final (ax, ay) = point.offsetTo(points[i]);
    final (bx, by) = point.offsetTo(points[i + 1]);
    final dx = bx - ax;
    final dy = by - ay;
    final squared = dx * dx + dy * dy;
    var t = squared == 0 ? 0.0 : -(ax * dx + ay * dy) / squared;
    // Stay inside both the segment and the searched part of the route.
    t = t.clamp(
      math.max(0.0, (from - start) / size),
      math.min(1.0, (to - start) / size),
    );
    final x = ax + dx * t;
    final y = ay + dy * t;
    return RouteMatch(start + size * t, math.sqrt(x * x + y * y));
  }

  /// The closest spot of the route between [from] and [to].
  RouteMatch nearest(GeoPoint point, {double from = 0, double? to}) {
    final first = from.clamp(0.0, length);
    final last = (to ?? length).clamp(first, length);
    RouteMatch? best;
    for (var i = _segmentAt(first); i < points.length - 1; i++) {
      if (_distances[i] > last) break;
      final match = _matchSegment(i, point, first, last);
      if (best == null || match.offset < best.offset) best = match;
    }
    return best!;
  }

  /// Every separate pass of the route within [within] meters of [point]: its
  /// closest spot, in route order. A route that goes out and back along one
  /// road passes a point twice.
  List<RouteMatch> passes(
    GeoPoint point, {
    required double within,
    double from = 0,
    double? to,
  }) {
    final first = from.clamp(0.0, length);
    final last = (to ?? length).clamp(first, length);
    final result = <RouteMatch>[];
    RouteMatch? best;
    for (var i = _segmentAt(first); i < points.length - 1; i++) {
      if (_distances[i] > last) break;
      final match = _matchSegment(i, point, first, last);
      if (match.offset <= within) {
        if (best == null || match.offset < best.offset) best = match;
        // The pass ends here when the line leaves the circle before the end
        // of this segment.
        if (points[i + 1].distanceTo(point) > within) {
          result.add(best);
          best = null;
        }
      } else if (best != null) {
        result.add(best);
        best = null;
      }
    }
    if (best != null) result.add(best);
    return result;
  }
}
