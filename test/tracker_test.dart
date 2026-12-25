import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:geo_corridor/src/core/event.dart';
import 'package:geo_corridor/src/core/geo_point.dart';
import 'package:geo_corridor/src/core/route_line.dart';
import 'package:geo_corridor/src/core/settings.dart';
import 'package:geo_corridor/src/core/state.dart';
import 'package:geo_corridor/src/core/tracker.dart';

import 'support.dart';

const driving = CorridorSettings.driving();

/// Feeds a tracker one input after another.
class Trip {
  Trip(List<GeoPoint> route, [this.settings = driving])
    : tracker = CorridorTracker(RouteLine(route), settings);

  final CorridorSettings settings;
  final CorridorTracker tracker;
  final events = <CorridorEvent>[];
  var state = const TrackerState();
  var second = 0;

  List<String> get log => [for (final e in events) e.type.name];

  DateTime get now => epoch.add(Duration(seconds: second));

  void _take(TrackerStep step) {
    // Every state must survive being saved.
    state = TrackerState.fromJson(
      jsonDecode(jsonEncode(step.state.toJson())) as Map<String, Object?>,
    );
    events.addAll(step.events);
  }

  void fix(double east, double north, {double? accuracy = 10}) {
    second += 1;
    _take(
      tracker.onFix(
        state,
        fixAt(east, north, second: second, accuracy: accuracy),
        now,
      ),
    );
  }

  void fence(String key, bool entered, [LocationFix? fix]) {
    second += 1;
    _take(tracker.onFence(state, key, entered: entered, fix: fix, now: now));
  }

  /// Drives through [path] with the app closed: only [FakeOs] reports. The OS
  /// looks at the location every [step] meters.
  void driveClosed(
    List<GeoPoint> path, {
    double step = 100,
    bool located = true,
    math.Random? noise,
    double accuracy = 20,
    void Function()? onStep,
  }) {
    final line = RouteLine(path);
    final os = FakeOs()..sync(tracker.fences(state));
    for (var along = 0.0; along <= line.length + step; along += step) {
      var position = line.pointAt(along);
      if (noise != null) {
        position = GeoPoint(
          position.latitude + (noise.nextDouble() - .5) * accuracy / 111195,
          position.longitude + (noise.nextDouble() - .5) * accuracy / 111195,
        );
      }
      second += 10;
      final crossings = os.move(position);
      // The platforms promise no order for crossings found together.
      if (noise != null) crossings.shuffle(noise);
      for (final (key, entered) in crossings) {
        // Removed by an earlier crossing of the same look: the plugin drops it.
        if (!os.fences.containsKey(key)) continue;
        _take(
          tracker.onFence(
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
        final fences = tracker.fences(state);
        expect(fences.length, lessThanOrEqualTo(settings.maxActiveFences));
        expect(fences.map((f) => f.key).toSet(), hasLength(fences.length));
        os.sync(fences);
      }
      onStep?.call();
    }
  }
}

void main() {
  final straight = [at(0, 0), at(20000, 0)];

  group('with fixes from the app', () {
    test('joins, progresses, leaves, returns and arrives', () {
      final trip = Trip([at(0, 0), at(5000, 0)]);
      trip.fix(0, 500); // Not there yet.
      expect(trip.state.status, CorridorStatus.approaching);
      expect(trip.log, isEmpty);
      for (var x = 0.0; x <= 2000; x += 100) {
        trip.fix(x, 5);
      }
      expect(trip.log, ['progress', 'progress']);
      for (var y = 100.0; y <= 400; y += 100) {
        trip.fix(2000, y);
      }
      expect(trip.log.last, 'offRoute');
      expect(trip.events.last.distanceMeters, closeTo(2000, 2));
      expect(trip.events.last.offsetMeters, greaterThan(50));
      trip.fix(2500, 0);
      expect(trip.log.last, 'backOnRoute');
      for (var x = 2600.0; x <= 5000; x += 100) {
        trip.fix(x, 0);
      }
      expect(trip.log.last, 'arrived');
      expect(trip.log.where((e) => e == 'arrived'), hasLength(1));
      expect(trip.events.last.fraction, 1);
      expect(trip.tracker.fences(trip.state), isEmpty);
    });

    test('one bad fix is not leaving the route', () {
      final trip = Trip(straight)..fix(1000, 0);
      trip
        ..fix(1030, 300)
        ..fix(1060, 300)
        ..fix(1090, 0)
        ..fix(1120, 300)
        ..fix(1150, 300);
      expect(trip.log, ['progress']);
      trip.fix(1180, 300);
      expect(trip.log, ['progress', 'offRoute']);
    });

    test('an inaccurate fix gets the benefit of the doubt', () {
      final trip = Trip(straight)..fix(1000, 0);
      for (var i = 0; i < 10; i++) {
        trip.fix(1000, 120, accuracy: 100);
      }
      expect(trip.state.status, CorridorStatus.onRoute);
    });

    test('old, repeated and impossible fixes are ignored', () {
      final trip = Trip(straight)..fix(1000, 0);
      final before = jsonEncode(trip.state.toJson());
      final now = trip.now;
      for (final fix in [
        fixAt(3000, 0, second: trip.second),
        fixAt(3000, 0, second: trip.second - 1),
        LocationFix(point: const GeoPoint(200, 0), timestamp: now),
      ]) {
        final step = trip.tracker.onFix(trip.state, fix, now);
        expect(jsonEncode(step.state.toJson()), before);
        expect(step.events, isEmpty);
      }
      final late = now.add(const Duration(minutes: 10));
      final step = trip.tracker.onFix(
        trip.state,
        fixAt(3000, 0, second: trip.second + 1),
        late,
      );
      expect(jsonEncode(step.state.toJson()), before);
    });

    test('a crossing of the route with itself does not make it jump', () {
      // Passes (1000, 0) at 1000 m and again at 5000 m.
      final trip = Trip([
        at(0, 0),
        at(2000, 0),
        at(2000, 1000),
        at(1000, 1000),
        at(1000, -1000),
      ]);
      for (var x = 0.0; x <= 1600; x += 50) {
        trip.fix(x, 0);
      }
      expect(trip.state.distance, closeTo(1600, 60));
    });

    test('follows a road used out and back, and ends at the start', () {
      final trip = Trip([at(0, 0), at(3000, 0), at(0, 0)]);
      for (var x = 0.0; x <= 3000; x += 20) {
        trip.fix(x, 3);
      }
      expect(trip.state.distance, closeTo(3000, 60));
      for (var x = 2980.0; x >= 1500; x -= 20) {
        trip.fix(x, -3);
      }
      expect(trip.state.distance, closeTo(4500, 60));
      for (var x = 1480.0; x >= 0; x -= 20) {
        trip.fix(x, -3);
      }
      expect(trip.log.last, 'arrived');
      expect(trip.log, isNot(contains('offRoute')));
    });

    test('follows someone who turns around', () {
      final trip = Trip(straight);
      for (var x = 0.0; x <= 5000; x += 100) {
        trip.fix(x, 0);
      }
      for (var x = 4900.0; x >= 3000; x -= 100) {
        trip.fix(x, 0);
      }
      expect(trip.state.distance, closeTo(3000, 100));
      expect(trip.log, isNot(contains('offRoute')));
    });
  });

  group('with the app closed', () {
    test('follows a long route with 20 fences', () {
      final trip = Trip(straight);
      trip.driveClosed(straight);
      expect(trip.log.first, 'progress');
      expect(trip.log.last, 'arrived');
      expect(trip.log, isNot(contains('offRoute')));
      expect(
        trip.log.where((e) => e == 'progress').length,
        inExclusiveRange(12, 22),
      );
    });

    test('works without any location in the events', () {
      final trip = Trip(straight);
      trip.driveClosed(straight, located: false);
      expect(trip.log.last, 'arrived');
      expect(trip.log, isNot(contains('offRoute')));
    });

    test('notices leaving, and joining again beyond the window', () {
      final trip = Trip(straight);
      double? noticedAt;
      trip.driveClosed(
        [
          at(0, 0),
          at(3000, 0),
          at(3000, 3000),
          at(16000, 3000),
          at(16000, 0),
          at(20000, 0),
        ],
        onStep: () {
          if (trip.log.lastOrNull == 'offRoute') {
            noticedAt ??= trip.events.last.offsetMeters;
          }
        },
      );
      expect(noticedAt, lessThan(400));
      expect(trip.log.where((e) => e == 'offRoute'), hasLength(1));
      expect(trip.log.where((e) => e == 'backOnRoute'), hasLength(1));
      expect(
        trip.events
            .firstWhere((e) => e.type == CorridorEventType.backOnRoute)
            .distanceMeters,
        closeTo(16000, 500),
      );
      expect(trip.log.last, 'arrived');
    });

    test('arriving over another road still counts', () {
      final trip = Trip(straight);
      trip.driveClosed([
        at(0, 0),
        at(3000, 0),
        at(3000, 4000),
        at(20300, 4000),
        at(20020, 0),
      ]);
      expect(trip.log.last, 'arrived');
    });

    test('a round trip does not end where it starts', () {
      final loop = [
        at(0, 0),
        at(1500, 0),
        at(1500, 1500),
        at(0, 1500),
        at(0, 0),
      ];
      final trip = Trip(loop);
      var early = false;
      trip.driveClosed(
        loop,
        onStep: () => early |=
            trip.state.status == CorridorStatus.arrived && trip.second < 500,
      );
      expect(early, isFalse);
      expect(trip.log.last, 'arrived');
      expect(trip.log, isNot(contains('offRoute')));
    });

    group('a loop followed from next to its end', () {
      // The end is 80 m from the start, on the next street.
      final loop = [
        at(80, 0),
        at(1500, 0),
        at(1500, 1500),
        at(0, 1500),
        at(0, 0),
      ];

      test('waits for the start, then ends at the end', () {
        final trip = Trip(loop);
        trip.fix(0, 20);
        expect(trip.state.status, CorridorStatus.approaching);
        for (var north = 300; north >= 0; north -= 10) {
          trip.fix(0, north.toDouble());
        }
        expect(trip.log, isEmpty);
        trip.driveClosed(loop);
        expect(trip.events.first.distanceMeters, lessThan(500));
        expect(trip.log.last, 'arrived');
        expect(trip.log, isNot(contains('offRoute')));
      });

      test('from any place between the two, and however it is noticed', () {
        for (var east = -20; east <= 120; east += 10) {
          for (var north = -20; north <= 100; north += 20) {
            for (final step in [10.0, 50.0, 150.0, 350.0]) {
              for (final located in [true, false]) {
                final trip = Trip(loop);
                trip.fix(east.toDouble(), north.toDouble());
                trip.driveClosed(
                  [at(east.toDouble(), north.toDouble()), ...loop],
                  step: step,
                  located: located,
                );
                final reason = 'from $east, $north, $step m, $located';
                expect(trip.log.last, 'arrived', reason: reason);
                final took = trip.events.last.time.difference(epoch).inSeconds;
                expect(took, greaterThan(trip.second * .85), reason: reason);
              }
            }
          }
        }
      });

      test('standing there does not end it', () {
        for (var east = -20; east <= 120; east += 5) {
          final trip = Trip(loop);
          trip.fix(90, 0);
          for (var i = 0; i < 20; i++) {
            trip.fix(east.toDouble(), 10);
          }
          expect(trip.log, isNot(contains('arrived')), reason: 'at $east');
        }
      });

      test('also when only a geofence tells', () {
        final trip = Trip(loop);
        final last = trip.tracker.route.length ~/ driving.fenceSpacingMeters;
        trip.fence('$last', true);
        trip.fence('end', true);
        expect(trip.log, isEmpty);
        trip.fence('0', true);
        expect(trip.events.single.distanceMeters, lessThan(300));
      });
    });

    test('out and back along one road', () {
      final route = [at(0, 0), at(6000, 0), at(0, 0)];
      final trip = Trip(route);
      trip.driveClosed(route);
      expect(trip.log.last, 'arrived');
      expect(trip.log, isNot(contains('offRoute')));
    });

    test('joins in the middle', () {
      final trip = Trip(straight);
      // Where the device is when tracking starts, as start() passes it.
      trip.fix(9000, 2000);
      trip.driveClosed([at(9000, 2000), at(9000, 0), at(20000, 0)]);
      expect(trip.events.first.type, CorridorEventType.progress);
      expect(trip.events.first.distanceMeters, closeTo(9000, 500));
      expect(trip.log.last, 'arrived');
    });

    for (final (name, settings, step) in [
      ('driving', const CorridorSettings.driving(), 150.0),
      ('cycling', const CorridorSettings.cycling(), 60.0),
      ('walking', const CorridorSettings.walking(), 30.0),
    ]) {
      test('$name: random routes give no false alarm, and end', () {
        for (var seed = 0; seed < 1500; seed++) {
          final random = math.Random(seed);
          var x = 0.0, y = 0.0, heading = 0.0;
          final route = [at(0, 0)];
          for (var i = 0; i < 60; i++) {
            heading += (random.nextDouble() - .5) * 1.6;
            final length = 50 + random.nextDouble() * 400;
            x += math.cos(heading) * length;
            y += math.sin(heading) * length;
            route.add(at(x, y));
          }
          final trip = Trip(route, settings);
          trip.driveClosed(route, step: step, noise: random);
          expect(trip.log, isNot(contains('offRoute')), reason: 'seed $seed');
          expect(trip.log.last, 'arrived', reason: 'seed $seed');
        }
      });
    }

    test('random detours are noticed', () {
      for (var seed = 0; seed < 1500; seed++) {
        final random = math.Random(seed);
        final leave = 1000 + random.nextDouble() * 15000;
        final side = random.nextBool() ? 1 : -1;
        final away = 1000 + random.nextDouble() * 4000;
        final trip = Trip(straight);
        trip.driveClosed(
          [at(0, 0), at(leave, 0), at(leave + 300, side * away)],
          step: 150,
          noise: random,
        );
        expect(trip.state.status, CorridorStatus.offRoute, reason: '$seed');
        expect(
          trip.log.where((e) => e == 'offRoute'),
          hasLength(1),
          reason:
              '$seed $away ${trip.events.map((e) => '${e.type.name} ${e.offsetMeters} ${e.distanceMeters}')}',
        );
        expect(trip.events.last.offsetMeters, lessThan(500), reason: '$seed');
      }
    });
  });

  // From a drive with version 0.2.3 on an iPhone with the app closed: a detour
  // of 260 m for 48 seconds. iOS reported leaving two older geofences, and never
  // the last one.
  group('far off the route, but not out of the last geofence', () {
    Trip driven() =>
        Trip([
            at(0, 0),
            at(5000, 0),
          ], driving.copyWith(fenceRadiusMeters: 80, fenceSpacingMeters: 120))
          ..fence('0', true, fixAt(0, 0, second: 1, accuracy: 6))
          ..fence('5', true, fixAt(530, 0, second: 2, accuracy: 6))
          ..fence('6', true, fixAt(660, 0, second: 3, accuracy: 6))
          ..fence('7', true, fixAt(793, 0, second: 4, accuracy: 6));

    test('two precise locations are enough', () {
      final trip = driven()
        ..fence('5', false, fixAt(850, 228, second: 5, accuracy: 6));
      expect(trip.log, ['progress']);
      trip.fence('6', false, fixAt(900, 260, second: 6, accuracy: 6));
      expect(trip.log, ['progress', 'offRoute']);
      expect(trip.events.last.offsetMeters, closeTo(260, 2));
      trip.fence('8', true, fixAt(1000, 20, second: 7, accuracy: 6));
      expect(trip.log, ['progress', 'offRoute', 'backOnRoute']);
    });

    test('one location is not, also when two geofences report it', () {
      final same = fixAt(850, 260, second: 5, accuracy: 6);
      final trip = driven()
        ..fence('5', false, same)
        ..fence('6', false, same)
        ..fence('8', true, fixAt(960, 0, second: 7, accuracy: 6))
        ..fence('8', false, fixAt(1100, 260, second: 8, accuracy: 6));
      expect(trip.log, ['progress']);
    });

    test('nor are rough ones, or ones closer to the route', () {
      for (final (north, accuracy) in [(228.0, 120.0), (125.0, 6.0)]) {
        final trip = driven()
          ..fence('5', false, fixAt(850, north, second: 5, accuracy: accuracy))
          ..fence('6', false, fixAt(900, north, second: 6, accuracy: accuracy));
        expect(trip.log, ['progress'], reason: '$north m, ±$accuracy m');
      }
    });

    test('locations from the app still take three', () {
      final trip = driven()
        ..fix(850, 260, accuracy: 6)
        ..fix(900, 260, accuracy: 6);
      expect(trip.log, ['progress']);
      trip.fix(950, 260, accuracy: 6);
      expect(trip.log, ['progress', 'offRoute']);
    });
  });

  // From a drive with version 0.2.2, right after a restart of the phone: it
  // stood 95 m from the route, not on it yet, with rough locations.
  group('standing next to the route with rough locations', () {
    Trip parked() => Trip(
      [at(0, 0), at(2000, 0)],
      driving.copyWith(fenceRadiusMeters: 80, fenceSpacingMeters: 120),
    )..fence('a0', true, fixAt(0, 95, second: 1, accuracy: 4));

    test('is not joining it, so not leaving it either', () {
      final trip = parked()
        ..fence('a1', true, fixAt(0, 93, second: 2, accuracy: 64));
      final same = fixAt(0, 98, second: 3, accuracy: 37);
      trip
        ..fence('1', true, same)
        ..fence('2', true, same)
        ..fence('1', false, fixAt(0, 95, second: 5, accuracy: 43));
      expect(trip.log, isEmpty);
      trip.fence('0', true, fixAt(5, 35, second: 6, accuracy: 11));
      expect(trip.log, ['progress']);
    });

    test('joins when a geofence of the route is entered', () {
      final trip = parked()
        ..fence('0', true, fixAt(0, 70, second: 2, accuracy: 64));
      expect(trip.log, ['progress']);
    });

    test('next to the end of a loop, is not joining its start', () {
      // Its geofences there are entered, but the start is 95 m away.
      final loop = [at(95, 0), at(500, 0), at(500, 500), at(0, 500), at(0, 0)];
      final settings = driving.copyWith(
        fenceRadiusMeters: 80,
        fenceSpacingMeters: 120,
      );
      final last = RouteLine(loop).length ~/ settings.fenceSpacingMeters;
      for (final key in ['${last - 1}', '$last', 'end']) {
        final trip = Trip(loop, settings)
          ..fence('$last', true, fixAt(0, 0, second: 1, accuracy: 4))
          ..fence(key, true, fixAt(0, 0, second: 2, accuracy: 64))
          ..fence('$last', true, fixAt(0, -5, second: 3, accuracy: 37))
          ..fence('$last', false, fixAt(0, -5, second: 4, accuracy: 37))
          ..fence('$last', true, fixAt(-5, -5, second: 5, accuracy: 37));
        expect(trip.log, isEmpty, reason: key);
        trip.fence('0', true, fixAt(30, 0, second: 6, accuracy: 64));
        expect(trip.log, ['progress'], reason: key);
      }
    });

    test('one location reported by several geofences counts once', () {
      final trip = Trip([at(0, 0), at(5000, 0)])
        ..fix(0, 0)
        ..fence('0', true, fixAt(10, 0, second: 2));
      final same = fixAt(100, 200, second: 3);
      trip
        ..fence('1', true, same)
        ..fence('2', true, same)
        ..fence('3', true, same);
      expect(trip.log, ['progress']);
      expect(trip.state.offVotes, 1);
    });
  });

  group('mixing both', () {
    test('a fence does not overrule a newer fix', () {
      final trip = Trip(straight);
      for (var x = 0.0; x <= 1000; x += 100) {
        trip.fix(x, 0);
      }
      for (var i = 0; i < 4; i++) {
        trip.fix(1000, 100.0 + i);
      }
      expect(trip.log.last, 'offRoute');
      // 100 m off is inside the 250 m fence.
      trip.fence('3', true, fixAt(1000, 0, second: 1));
      trip.fence('3', true);
      expect(trip.state.status, CorridorStatus.offRoute);
      trip.fix(1000, 0);
      trip.fence('3', false, fixAt(1000, 0, second: 1));
      expect(trip.state.status, CorridorStatus.onRoute);
    });

    test('leaving the last fence counts when the last fix was off as well', () {
      for (final north in [0.0, 200.0]) {
        final trip = Trip(straight);
        for (var x = 0.0; x <= 1200; x += 100) {
          trip.fix(x, 0);
        }
        trip.fence('3', true);
        trip.fix(1200, north);
        expect(trip.state.status, CorridorStatus.onRoute);
        trip.fence('3', false);
        expect(
          trip.state.status,
          north == 0 ? CorridorStatus.onRoute : CorridorStatus.offRoute,
        );
      }
    });

    test('nothing happens after arriving', () {
      final trip = Trip([at(0, 0), at(1000, 0)])
        ..fix(0, 0)
        ..fix(1000, 0);
      expect(trip.log.last, 'arrived');
      final count = trip.events.length;
      trip
        ..fix(0, 0)
        ..fence('1', false)
        ..fence('end', true);
      expect(trip.events, hasLength(count));
    });
  });

  test('settings that cannot work are refused', () {
    for (final preset in const [
      CorridorSettings.driving(),
      CorridorSettings.cycling(),
      CorridorSettings.walking(),
    ]) {
      preset.validate();
      expect(preset.maxActiveFences, 20);
      final copy = CorridorSettings.fromJson(
        jsonDecode(jsonEncode(preset.toJson())) as Map<String, Object?>,
      );
      expect(copy.toJson(), preset.toJson());
    }
    for (final bad in [
      driving.copyWith(fenceSpacingMeters: 500),
      driving.copyWith(toleranceMeters: 0),
      driving.copyWith(toleranceMeters: 251),
      driving.copyWith(maxActiveFences: 4),
      driving.copyWith(maxActiveFences: 101),
      driving.copyWith(offRouteConfirmations: 0),
      driving.copyWith(fencesBehind: -1),
    ]) {
      expect(bad.validate, throwsArgumentError);
    }
  });
}
