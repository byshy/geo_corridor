import 'package:flutter_test/flutter_test.dart';
import 'package:geo_corridor/src/core/geo_point.dart';
import 'package:geo_corridor/src/core/route_line.dart';

import 'support.dart';

void main() {
  test('measures along and away from the line', () {
    final line = RouteLine([at(0, 0), at(1000, 0), at(1000, 1000)]);
    expect(line.length, closeTo(2000, 2));
    final match = line.nearest(at(1030, 400));
    expect(match.along, closeTo(1400, 2));
    expect(match.offset, closeTo(30, 0.5));
    expect(line.pointAt(1500).distanceTo(at(1000, 500)), lessThan(1));
    expect(line.pointAt(-5), line.points.first);
    expect(line.pointAt(99999).distanceTo(line.end), lessThan(0.01));
  });

  test('only searches the given part', () {
    final line = RouteLine([at(0, 0), at(5000, 0)]);
    final match = line.nearest(at(4000, 0), from: 500, to: 1000);
    expect(match.along, closeTo(1000, 0.1));
    expect(match.offset, closeTo(3000, 3));
  });

  test('finds both passes of a road used out and back', () {
    final line = RouteLine([at(0, 0), at(2000, 0), at(0, 0)]);
    final passes = line.passes(at(500, 10), within: 50);
    expect(passes, hasLength(2));
    expect(passes[0].along, closeTo(500, 1));
    expect(passes[1].along, closeTo(3500, 2));
  });

  test('many short segments are one pass', () {
    final line = RouteLine([for (var i = 0; i <= 400; i++) at(i * 5.0, 0)]);
    final passes = line.passes(at(1000, 5), within: 50);
    expect(passes, hasLength(1));
    expect(passes.single.along, closeTo(1000, 1));
  });

  test('a long segment passing by twice is two passes', () {
    final line = RouteLine([at(0, 0), at(3000, 0), at(3000, 500), at(0, 500)]);
    expect(line.passes(at(1000, 250), within: 300), hasLength(2));
  });

  test('works across the date line', () {
    final line = RouteLine(const [GeoPoint(0, 179.99), GeoPoint(0, -179.99)]);
    expect(line.length, closeTo(2224, 2));
    expect(line.nearest(const GeoPoint(0.001, 180)).along, closeTo(1112, 2));
    expect(line.pointAt(1500).longitude, closeTo(-179.9965, 0.001));
  });

  test('refuses routes that are not a line', () {
    expect(() => RouteLine([]), throwsArgumentError);
    expect(() => RouteLine([at(0, 0), at(0, 0)]), throwsArgumentError);
    expect(
      () => RouteLine(const [GeoPoint(0, 0), GeoPoint(91, 0)]),
      throwsArgumentError,
    );
    expect(
      () => RouteLine(const [GeoPoint(0, 0), GeoPoint(double.nan, 0)]),
      throwsArgumentError,
    );
  });
}
