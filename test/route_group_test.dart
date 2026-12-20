import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:geo_corridor/src/core/event.dart';
import 'package:geo_corridor/src/core/geo_point.dart';
import 'package:geo_corridor/src/core/route_group.dart';
import 'package:geo_corridor/src/core/route_line.dart';
import 'package:geo_corridor/src/core/settings.dart';
import 'package:geo_corridor/src/core/state.dart';

import 'support.dart';

const driving = CorridorSettings.driving();

RouteGroup groupOf(
  Map<String, List<GeoPoint>> routes, [
  CorridorSettings settings = driving,
]) => RouteGroup([
  for (final points in routes.values) RouteLine(points),
], settings);

/// Feeds a group one input after another.
class Trip {
  Trip(Map<String, List<GeoPoint>> routes, [this.settings = driving])
    : group = groupOf(routes, settings),
      names = [...routes.keys] {
    state = group.initial;
  }

  final CorridorSettings settings;
  final RouteGroup group;
  final List<String> names;
  late GroupState state;
  final events = <CorridorEvent>[];
  var second = 0;

  /// Every event but the plain progress ones.
  List<String> get log => [
    for (final e in events)
      if (e.type != CorridorEventType.progress || e.previousRouteIndex != null)
        [
          '${e.type.name} ${names[e.routeIndex]}',
          if (e.previousRouteIndex case final previous?)
            'after ${names[previous]}',
        ].join(' '),
  ];

  DateTime get now => epoch.add(Duration(seconds: second));

  void _take(GroupStep step) {
    // Every state must survive being saved.
    state = GroupState.fromJson(
      jsonDecode(jsonEncode(step.state.toJson())) as Map<String, Object?>,
    );
    events.addAll(step.events);
    final fences = group.fences(state);
    expect(fences.length, lessThanOrEqualTo(settings.maxActiveFences));
    expect(fences.map((f) => f.key).toSet(), hasLength(fences.length));
  }

  void fix(GeoPoint point, {double accuracy = 10}) {
    second += 1;
    final fix = LocationFix(
      point: point,
      timestamp: now,
      accuracyMeters: accuracy,
    );
    _take(group.onFix(state, fix, now));
  }

  void driveOpen(
    List<GeoPoint> path, {
    double step = 30,
    math.Random? noise,
    double accuracy = 10,
  }) {
    final line = RouteLine(path);
    for (var d = 0.0; d <= line.length + step; d += step) {
      fix(_noisy(line.pointAt(d), noise, accuracy), accuracy: accuracy);
    }
  }

  /// Only the OS reports, which looks every [step] meters.
  void driveClosed(
    List<GeoPoint> path, {
    double step = 100,
    double phase = 0,
    bool located = true,
    math.Random? noise,
    double accuracy = 20,
  }) {
    final line = RouteLine(path);
    final os = FakeOs()..sync(group.fences(state));
    for (var d = phase; d <= line.length + 3 * step; d += step) {
      second += 5;
      final position = _noisy(line.pointAt(d), noise, accuracy);
      // New fences are looked at right away, as the OS does.
      for (var round = 0; round < 6; round++) {
        final crossings = os.move(position);
        if (crossings.isEmpty) break;
        for (final (key, entered) in crossings) {
          if (!os.fences.containsKey(key)) continue;
          _take(
            group.onFence(
              state,
              key,
              entered: entered,
              fix: located
                  ? LocationFix(
                      point: position,
                      timestamp: now,
                      accuracyMeters: accuracy,
                    )
                  : null,
              now: now,
            ),
          );
          os.sync(group.fences(state));
        }
      }
    }
  }

  static GeoPoint _noisy(GeoPoint p, math.Random? noise, double accuracy) {
    if (noise == null) return p;
    final angle = noise.nextDouble() * 2 * math.pi;
    final size = noise.nextDouble() * accuracy;
    return p.interpolate(
      GeoPoint(p.latitude + math.sin(angle), p.longitude + math.cos(angle)),
      size / 111195,
    );
  }
}

void main() {
  // One road for 3 km, then straight on or 2.5 km north first.
  final straight = [at(0, 0), at(3000, 0), at(6000, 0)];
  final north = [at(0, 0), at(3000, 0), at(3000, 2500), at(6000, 2500)];
  final routes = {'straight': straight, 'north': north};
  // Takes north, leaves it, and joins straight at 4000 m.
  final across = [
    at(0, 0),
    at(3000, 0),
    at(3000, 2500),
    at(4000, 2500),
    at(4000, 0),
    at(6000, 0),
  ];
  const acrossLog = [
    'progress north after straight',
    'offRoute north',
    'backOnRoute straight after north',
    'arrived straight',
  ];

  for (final (name, drive) in <(String, void Function(Trip, List<GeoPoint>))>[
    ('with fixes from the app', (trip, path) => trip.driveOpen(path)),
    ('with the app closed', (trip, path) => trip.driveClosed(path)),
  ]) {
    group(name, () {
      test('on a shared road it is on the first one, and never changes', () {
        final trip = Trip(routes);
        drive(trip, straight);
        expect(trip.log, ['arrived straight']);
        expect(trip.events.first.type, CorridorEventType.progress);
        expect(trip.events.every((e) => e.routeIndex == 0), isTrue);
      });

      test('taking the other one is told once, and is not leaving', () {
        final trip = Trip(routes);
        drive(trip, north);
        expect(trip.log, ['progress north after straight', 'arrived north']);
        final change = trip.events.firstWhere(
          (e) => e.previousRouteIndex != null,
        );
        expect(change.distanceMeters, inInclusiveRange(2950, 3700));
        expect(change.routeLengthMeters, closeTo(8500, 5));
        expect(trip.events.last.fraction, 1);
      });

      test('is off the route only after leaving all of them', () {
        final trip = Trip(routes);
        drive(trip, across);
        expect(trip.log, acrossLog);
        final off = trip.events.firstWhere(
          (e) => e.type == CorridorEventType.offRoute,
        );
        expect(off.offsetMeters, inInclusiveRange(50, 600));
      });

      test('the end of a route is no arrival while on another', () {
        final trip = Trip({
          'through': [at(0, 0), at(8000, 0)],
          'short': [at(0, 0), at(4000, 0)],
        });
        drive(trip, [at(0, 0), at(8000, 0)]);
        expect(trip.log, ['arrived through']);
      });

      test('starting at the end of another route is no arrival', () {
        final trip = Trip({
          'there': [at(0, 0), at(6000, 0)],
          'and back': [at(6000, 0), at(0, 0)],
        });
        drive(trip, [at(6000, 0), at(0, 0)]);
        expect(trip.log, ['arrived and back']);
      });

      test('routes that meet again at the end arrive once', () {
        final around = [at(0, 0), at(0, 1500), at(6000, 1500), at(6000, 0)];
        final trip = Trip({'straight': straight, 'around': around});
        drive(trip, around);
        expect(trip.log, ['progress around after straight', 'arrived around']);
      });
    });
  }

  test('an unsteady location does not make close routes take turns', () {
    for (var seed = 0; seed < 40; seed++) {
      final noise = math.Random(seed);
      final close = {
        'a': [at(0, 0), at(6000, 0)],
        'b': [at(0, 40), at(6000, 40)],
      };
      final open = Trip(close)
        ..driveOpen([at(0, 20), at(6000, 20)], noise: noise, accuracy: 25);
      expect(open.log, ['arrived a'], reason: 'open, seed $seed');
      final closed = Trip(close)
        ..driveClosed([at(0, 20), at(6000, 20)], noise: noise, accuracy: 60);
      expect(closed.log, ['arrived a'], reason: 'closed, seed $seed');
    }
  });

  test('leaving is noticed however rarely the OS looks', () {
    for (final fences in [8, 12, 20]) {
      for (final step in [50.0, 100.0, 200.0, 400.0, 800.0]) {
        for (var phase = 0.0; phase < step; phase += step / 10) {
          final trip = Trip(routes, driving.copyWith(maxActiveFences: fences))
            ..driveClosed(across, step: step, phase: phase);
          expect(
            trip.log,
            acrossLog,
            reason: '$fences fences, a look every $step m, from $phase m',
          );
        }
      }
    }
  });

  test('geofences without any location tell the route as well', () {
    final trip = Trip(routes)..driveClosed(north, located: false);
    expect(trip.log, ['progress north after straight', 'arrived north']);
  });

  test('random routes: following any gives no false alarm, and ends', () {
    for (var seed = 0; seed < 150; seed++) {
      final random = math.Random(seed);
      final count = 2 + random.nextInt(4);
      final end = at(9000, 0);
      final all = {
        for (var r = 0; r < count; r++)
          '$r': [
            at(0, 0),
            for (var x = 1500; x < 9000; x += 1500)
              at(x.toDouble(), (random.nextDouble() - 0.5) * 5000),
            end,
          ],
      };
      final taken = '${random.nextInt(count)}';
      final trip = Trip(all)
        ..driveClosed(
          all[taken]!,
          step: 50 + random.nextDouble() * 250,
          noise: random,
        );
      expect(
        trip.events.where((e) => e.type == CorridorEventType.offRoute),
        isEmpty,
        reason: 'seed $seed: ${trip.log}',
      );
      expect(
        trip.log.last,
        startsWith('arrived $taken'),
        reason: 'seed $seed: ${trip.log}',
      );
    }
  });

  test('every route keeps fences, the one it is on the most', () {
    for (var count = 2; count <= 6; count++) {
      final trip = Trip({
        for (var r = 0; r < count; r++)
          '$r': [at(0, r * 1000), at(20000, r * 1000)],
      });
      List<int> perRoute() {
        final keys = trip.group.fences(trip.state).map((f) => f.key);
        return [
          for (var r = 0; r < count; r++)
            keys.where((k) => k.startsWith('${r}_') && !k.contains('a')).length,
        ];
      }

      expect(perRoute().every((n) => n >= 3), isTrue);
      trip.fix(at(8000, 1000));
      expect(trip.state.status, CorridorStatus.onRoute);
      final now = perRoute();
      expect(now[1], 20 - 3 * (count - 1));
      expect(now.where((n) => n == 3).length, greaterThanOrEqualTo(count - 1));
      // Away from all of them one fence follows the device.
      for (var i = 0; i < 3; i++) {
        trip.fix(at(8000, -3000));
      }
      expect(trip.state.status, CorridorStatus.offRoute);
      expect(
        trip.group.fences(trip.state).where((f) => f.key.contains('a')),
        hasLength(1),
      );
      expect(perRoute().every((n) => n >= 3), isTrue);
    }
  });

  test('too many routes for the fences are refused', () {
    Map<String, List<GeoPoint>> some(int n) => {
      for (var i = 0; i < n; i++) '$i': straight,
    };
    expect(() => groupOf(some(6)), returnsNormally);
    expect(() => groupOf(some(7)), throwsArgumentError);
    expect(
      () => groupOf(some(7), driving.copyWith(maxActiveFences: 23)),
      returnsNormally,
    );
    expect(() => groupOf({}), throwsArgumentError);
  });
}
