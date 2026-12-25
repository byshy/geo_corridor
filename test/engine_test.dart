import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:geo_corridor/src/core/engine.dart';
import 'package:geo_corridor/src/core/event.dart';
import 'package:geo_corridor/src/core/fence.dart';
import 'package:geo_corridor/src/core/log.dart';
import 'package:geo_corridor/src/core/ports.dart';
import 'package:geo_corridor/src/core/settings.dart';
import 'package:geo_corridor/src/core/state.dart';

import 'support.dart';

class _Killed implements Exception {}

class MemoryStore implements CorridorStore {
  final files = <String, String>{};
  Future<void> _last = Future.value();

  /// Throws at this many writes from now, as if the app was killed.
  int? killAfterWrites;

  @override
  Future<T> exclusive<T>(Future<T> Function() action) {
    final result = _last.then((_) => action());
    _last = result.then((_) {}, onError: (_) {});
    return result;
  }

  @override
  Future<String?> read(String name) async => files[name];

  @override
  Future<void> write(String name, String content) async {
    final left = killAfterWrites;
    if (left == 0) throw _Killed();
    if (left != null) killAfterWrites = left - 1;
    files[name] = content;
  }

  @override
  Future<void> delete(String name) async => files.remove(name);
}

class FakeMonitor implements FenceMonitor {
  final fences = <String, Fence>{};
  int limit = 20;
  int mostAtOnce = 0;
  int adds = 0;
  int stops = 0;
  String? lastProbe;
  final ensured = <SavedService>[];
  bool refuseService = false;

  /// Ids to report as left when the device is outside from the start.
  final probes = <String>{};

  /// Registered already when added without saying so: Android would not tell
  /// that the device is inside.
  final silent = <String>{};
  bool refuseRemovals = false;

  @override
  Future<Set<String>> add(
    List<Fence> fences,
    String Function(String key) idOf, {
    Set<String> probes = const {},
    Set<String> again = const {},
  }) async {
    adds++;
    lastProbe = probes.firstOrNull;
    this.probes.addAll(probes.map(idOf));
    final added = <String>{};
    for (final fence in fences) {
      final id = idOf(fence.key);
      if (!this.fences.containsKey(id) && this.fences.length >= limit) break;
      if (this.fences.containsKey(id) && !again.contains(fence.key)) {
        silent.add(fence.key);
      }
      this.fences[id] = fence;
      added.add(fence.key);
    }
    if (this.fences.length > mostAtOnce) mostAtOnce = this.fences.length;
    return added;
  }

  @override
  Future<bool> remove(String id) async {
    if (refuseRemovals) return false;
    fences.remove(id);
    return true;
  }

  @override
  Future<void> ensureService(SavedService service) async {
    if (refuseService) throw StateError('refused');
    ensured.add(service);
  }

  @override
  Future<void> stopService() async => stops++;
}

void main() {
  final route = [at(0, 0), at(20000, 0)];
  late MemoryStore store;
  late FakeMonitor monitor;
  late int second;

  DateTime now() => epoch.add(Duration(seconds: second));
  CorridorEngine engine() => CorridorEngine(store, monitor, clock: now);

  setUp(() {
    store = MemoryStore();
    monitor = FakeMonitor();
    second = 0;
  });

  Future<void> start([CorridorEngine? on]) => (on ?? engine()).start(
    routes: [route],
    settings: const CorridorSettings.driving(),
    ownsService: true,
  );

  Future<List<CorridorEvent>> fix(
    CorridorEngine on,
    double east, [
    double north = 0,
  ]) {
    second += 10;
    return on.addLocation(fixAt(east, north, second: second));
  }

  Future<List<CorridorEvent>> fence(
    CorridorEngine on,
    String id,
    bool entered,
    double east, [
    double north = 0,
  ]) {
    second += 10;
    return on.onFence(
      id,
      entered: entered,
      fix: fixAt(east, north, second: second),
    );
  }

  test('moves the window with the device, and never above the limit', () async {
    await start();
    expect(monitor.fences, hasLength(20));
    expect(monitor.lastProbe, '0');
    // A new engine each time: the app may be gone between two events.
    for (var x = 0.0; x <= 20000; x += 400) {
      await fix(engine(), x);
    }
    expect(monitor.mostAtOnce, 20);
    expect(monitor.fences, isEmpty);
    expect(monitor.stops, 1);
    final end = await engine().current();
    expect(end!.status, CorridorStatus.arrived);
    expect(end.fraction, 1);
  });

  test('fences that stay are not added again', () async {
    await start();
    final on = engine();
    await fix(on, 0);
    final adds = monitor.adds;
    await fix(on, 20);
    await fix(on, 40);
    expect(monitor.adds, adds);
  });

  test(
    'refuses to start when the OS takes nothing, and keeps nothing',
    () async {
      monitor.limit = 0;
      await expectLater(start(), throwsA(isA<CorridorException>()));
      expect(store.files, isEmpty);
      expect(await engine().current(), isNull);
    },
  );

  test('works with fewer fences, and asks for the rest again later', () async {
    monitor.limit = 12;
    await start();
    var progress = await engine().current();
    expect(progress!.activeFences, 12);
    expect(progress.isFullyMonitored, isFalse);
    final adds = monitor.adds;
    second += 5;
    await engine().addLocation(fixAt(0, 0, second: second));
    expect(monitor.adds, adds, reason: 'not on every location');
    monitor.limit = 20;
    second += 30;
    await fix(engine(), 10);
    progress = await engine().current();
    expect(progress!.activeFences, 20);
    expect(progress.isFullyMonitored, isTrue);
  });

  test('a new route replaces the old one and ignores its events', () async {
    await start();
    final old = monitor.fences.keys.firstWhere((id) => id.endsWith('/1'));
    second++;
    await start();
    expect(monitor.fences, hasLength(20));
    expect(monitor.fences.keys, isNot(contains(old)));
    expect(await fence(engine(), old, true, 400), isEmpty);
    expect((await engine().current())!.status, CorridorStatus.approaching);
  });

  test('being killed at any moment loses no fence', () async {
    for (var writes = 0; writes < 4; writes++) {
      setUpStore() {
        store = MemoryStore();
        monitor = FakeMonitor();
        second = 0;
      }

      setUpStore();
      await start();
      await fix(engine(), 0);
      store.killAfterWrites = writes;
      try {
        await fix(engine(), 2000);
      } on _Killed {
        // Started again for the next event.
      }
      store.killAfterWrites = null;
      await fix(engine(), 2020);
      final progress = await engine().current();
      expect(progress!.activeFences, monitor.fences.length);
      expect(monitor.fences, hasLength(20), reason: 'killed at write $writes');
      expect(monitor.fences.keys.any((id) => id.endsWith('/5')), isTrue);
    }
  });

  test('a fence that could not be removed is tried again', () async {
    await start();
    await fix(engine(), 0);
    monitor
      ..limit = 100
      ..refuseRemovals = true;
    await fix(engine(), 4000);
    expect(monitor.fences.length, greaterThan(20));
    monitor.refuseRemovals = false;
    await fix(engine(), 4010);
    expect(monitor.fences, hasLength(20));
  });

  test(
    'resume registers everything again and finds out where the device is',
    () async {
      await start();
      final id = monitor.fences.keys.firstWhere((id) => id.endsWith('/0'));
      await fence(engine(), id, true, 0);
      // Force stop: the OS forgets everything, and the device goes elsewhere.
      monitor.fences.clear();
      final progress = await engine().resume();
      expect(progress!.status, CorridorStatus.onRoute);
      expect(monitor.fences, hasLength(20));
      final probe = monitor.fences.keys.firstWhere(
        (id) => id.endsWith('/${monitor.lastProbe}'),
      );
      final events = await fence(engine(), probe, false, 3000, 9000);
      expect(events.single.type, CorridorEventType.offRoute);
    },
  );

  test('resume asks again about fences that are still registered', () async {
    await start();
    await engine().resume();
    expect(monitor.silent, isEmpty);
  });

  test('comes back however rarely the OS looks', () async {
    // 3 km along the route, a detour of 4 km, and 2 km to the end.
    (double, double) along(double d) => switch (d) {
      < 3000 => (d, 0),
      < 4500 => (3000, d - 3000),
      < 5500 => (d - 1500, 1500),
      < 7000 => (4000, 7000 - d),
      < 9000 => (d - 3000, 0),
      _ => (6000, 0),
    };
    for (final every in [100, 200, 400, 800, 1200]) {
      for (var phase = 0; phase < every; phase += 20) {
        store = MemoryStore();
        monitor = FakeMonitor();
        second = 0;
        final on = engine();
        await on.start(
          routes: [
            [at(0, 0), at(6000, 0)],
          ],
          settings: const CorridorSettings.driving().copyWith(
            maxActiveFences: 6,
          ),
          ownsService: true,
        );
        final known = <String, bool>{};
        final events = <CorridorEventType>[];
        for (var d = phase - every; d < 9000 + 3 * every; d += every) {
          final (east, north) = along(d < 0 ? 0 : d.toDouble());
          second += every ~/ 40;
          known.removeWhere((id, _) => !monitor.fences.containsKey(id));
          for (final MapEntry(key: id, value: fence)
              in monitor.fences.entries.toList()) {
            final isIn =
                fence.center.distanceTo(at(east, north)) <= fence.radiusMeters;
            final was = known[id] ?? (monitor.probes.contains(id) && !isIn);
            known[id] = isIn;
            if (isIn == was) continue;
            final fix = fixAt(east, north, second: second);
            events.addAll(
              (await on.onFence(id, entered: isIn, fix: fix))
                  .map((e) => e.type)
                  .where((t) => t != CorridorEventType.progress),
            );
          }
        }
        expect(events, [
          CorridorEventType.offRoute,
          CorridorEventType.backOnRoute,
          CorridorEventType.arrived,
        ], reason: 'a look every $every m, from $phase m');
      }
    }
  });

  test('killed on arrival: resume finishes the clean-up', () async {
    await start();
    await fix(engine(), 19000);
    expect(monitor.fences, isNotEmpty);
    store.killAfterWrites = 1;
    monitor.refuseRemovals = true;
    await expectLater(fix(engine(), 20000), throwsA(isA<_Killed>()));
    store.killAfterWrites = null;
    monitor.refuseRemovals = false;
    final progress = await engine().resume();
    expect(progress!.status, CorridorStatus.arrived);
    expect(monitor.fences, isEmpty);
    expect(monitor.stops, isPositive);
  });

  test('a location from the future does not block later ones', () async {
    await start();
    final on = engine();
    await on.addLocation(fixAt(0, 0, second: 100000));
    expect((await on.current())!.status, CorridorStatus.approaching);
    expect((await fix(on, 0)).single.type, CorridorEventType.progress);
  });

  test('works on after the clock was set back', () async {
    second = 100000;
    await start();
    await fix(engine(), 0);
    second = 0;
    expect((await fix(engine(), 2000)).single.type, CorridorEventType.progress);
  });

  test('the logger gets every decision, and may fail', () async {
    addTearDown(() => corridorLogger = null);
    final lines = <String>[];
    corridorLogger = lines.add;
    await start();
    final id = monitor.fences.keys.firstWhere((id) => id.endsWith('/0'));
    await fence(engine(), id, true, 0);
    await fence(engine(), 'geo_corridor/5/0', true, 0);
    await fix(engine(), 800);
    monitor.limit = 3;
    await engine().resume();
    await engine().stop();
    final all = lines.join('\n');
    for (final part in [
      'start: route of 2 points, 20000 m',
      'fence: entered $id',
      'events [progress]',
      'fence ignored, of an earlier route',
      'location: ',
      'geofences: removed [',
      'resume: onRoute',
      'stop: was onRoute',
    ]) {
      expect(all, contains(part));
    }

    corridorLogger = (_) => throw StateError('disk full');
    await start();
    expect(await engine().current(), isNotNull);
  });

  test('resume, stop and locations without a route do nothing', () async {
    expect(await engine().resume(), isNull);
    expect(await fix(engine(), 0), isEmpty);
    await engine().stop();
    expect(monitor.adds + monitor.stops, 0);
  });

  test('stop removes the fences and the state', () async {
    await start();
    await engine().stop();
    expect(monitor.fences, isEmpty);
    expect(monitor.stops, 1);
    expect(store.files, isEmpty);
  });

  test('saved state that cannot be read counts as no route', () async {
    await start();
    store.files['state.json'] = '{"uid": ';
    expect(await engine().current(), isNull);
    await start();
    expect(await engine().current(), isNotNull);
  });

  group('several routes', () {
    Future<void> startSeveral() => engine().start(
      routes: [
        [at(0, 0), at(6000, 0)],
        [at(0, 0), at(3000, 0), at(3000, 2500), at(6000, 2500)],
      ],
      settings: const CorridorSettings.driving(),
      ownsService: true,
    );

    test('are followed by a new engine for every event', () async {
      await startSeveral();
      expect(monitor.fences, hasLength(20));
      expect((await engine().current())!.routeIndex, isNull);
      await fix(engine(), 0);
      expect((await engine().current())!.routeIndex, 0);
      await fix(engine(), 3000);
      final events = [
        for (var y = 400.0; y <= 1600; y += 400)
          ...await fix(engine(), 3000, y),
      ];
      final change = events.singleWhere((e) => e.previousRouteIndex != null);
      expect((change.previousRouteIndex, change.routeIndex), (0, 1));
      final progress = await engine().resume();
      expect(progress!.routeIndex, 1);
      expect(progress.distanceMeters, closeTo(4600, 5));
      expect(progress.routeLengthMeters, closeTo(8500, 5));
      expect(monitor.mostAtOnce, 20);
      await fix(engine(), 6000, 2500);
      expect((await engine().current())!.status, CorridorStatus.arrived);
      expect(monitor.fences, isEmpty);
      expect(monitor.stops, 1);
    });

    test('leaving one while on another keeps the service', () async {
      await startSeveral();
      await fix(engine(), 0);
      for (var y = 400.0; y <= 1600; y += 400) {
        await fix(engine(), 3000, y);
      }
      expect(monitor.stops, 0);
      await engine().stop();
      expect(monitor.stops, 1);
      expect(monitor.fences, isEmpty);
      expect(store.files, isEmpty);
    });

    test('are replaced by a single one, and the other way round', () async {
      await startSeveral();
      second++;
      await start();
      expect(monitor.fences, hasLength(20));
      expect(monitor.fences.keys.every((id) => id.contains('/1/')), isTrue);
      second++;
      await startSeveral();
      expect(monitor.fences, hasLength(20));
      expect(monitor.fences.keys.every((id) => id.contains('/2/')), isTrue);
    });

    test('being killed at any moment loses no fence', () async {
      for (var writes = 0; writes < 4; writes++) {
        store = MemoryStore();
        monitor = FakeMonitor();
        second = 0;
        await startSeveral();
        await fix(engine(), 0);
        store.killAfterWrites = writes;
        try {
          await fix(engine(), 2000);
        } on _Killed {
          // Started again for the next event.
        }
        store.killAfterWrites = null;
        await fix(engine(), 2020);
        final progress = await engine().current();
        expect(progress!.activeFences, monitor.fences.length);
        expect(monitor.fences.length, inInclusiveRange(15, 20));
      }
    });
  });

  test('one route is told by its place as well', () async {
    await start();
    expect((await engine().current())!.routeIndex, 0);
    expect((await fix(engine(), 0)).single.routeIndex, 0);
  });

  test('a trip saved by version 0.1.0 goes on', () async {
    final flat = [
      for (final p in route) ...[p.latitude, p.longitude],
    ];
    store.files['route.json'] = jsonEncode({
      'version': 1,
      'uid': 7,
      'slot': 3,
      'ownsService': true,
      'settings': const CorridorSettings.driving().toJson(),
      'route': flat,
    });
    store.files['state.json'] = jsonEncode({
      'uid': 7,
      'tracker': {
        'status': 'onRoute',
        'distance': 2000.0,
        'center': 2000.0,
        'inside': ['5'],
        'offVotes': 0,
        'lastFixMs': null,
        'lastProgress': 2000.0,
        'anchor': null,
        'anchorRadius': 0.0,
        'anchorGeneration': 0,
      },
      'active': ['3', '4', '5', '6'],
      'settled': true,
      'refusedAtMs': null,
      'appFixMs': null,
      'pending': [
        {
          'id': 0,
          'attempts': 0,
          'event': {
            'type': 'progress',
            'source': 'geofence',
            'time': 0,
            'distance': 2000.0,
            'length': 20000.0,
            'offset': null,
          },
        },
      ],
      'nextPendingId': 1,
    });
    final progress = await engine().current();
    expect(progress!.status, CorridorStatus.onRoute);
    expect(progress.distanceMeters, 2000);
    expect(progress.routeIndex, 0);
    await fence(engine(), 'geo_corridor/3/6', true, 2300);
    expect((await engine().current())!.distanceMeters, closeTo(2300, 5));
    final delivered = <CorridorEvent>[];
    await engine().deliverPending((e) async {
      delivered.add(e);
      return true;
    });
    expect(delivered.single.routeIndex, 0);
  });

  test('tells how precise it is now', () async {
    await start();
    expect((await engine().current())!.detectionMeters, 250);
    await fix(engine(), 0);
    expect((await engine().current())!.detectionMeters, 50);
    second += 120;
    expect((await engine().current())!.detectionMeters, 250);
  });

  group('delivering in the background', () {
    Future<void> join() async {
      await start();
      final id = monitor.fences.keys.firstWhere((id) => id.endsWith('/0'));
      await fence(engine(), id, true, 0);
    }

    test('every event once', () async {
      await join();
      final seen = <String>[];
      Future<bool> handler(CorridorEvent e) async {
        seen.add(e.type.name);
        return true;
      }

      await engine().deliverPending(handler);
      await engine().deliverPending(handler);
      expect(seen, ['progress']);
    });

    test('a failing handler gets three chances', () async {
      await join();
      var calls = 0;
      for (var i = 0; i < 5; i++) {
        await engine().deliverPending((_) async {
          calls++;
          if (calls == 1) throw StateError('no network');
          return false;
        });
      }
      expect(calls, 3);
    });

    test('a route that ends where the device is stops the service', () async {
      await engine().start(
        routes: [route],
        settings: const CorridorSettings.driving(),
        ownsService: true,
        fix: fixAt(20000, 0),
      );
      expect((await engine().current())!.status, CorridorStatus.arrived);
      expect(monitor.stops, 1);
    });

    group('arriving with the app closed', () {
      Future<void> arrive() async {
        await start();
        await fix(engine(), 19700);
        final id = monitor.fences.keys.firstWhere((id) => id.endsWith('/end'));
        await fence(engine(), id, true, 19990);
      }

      test('stops the service once and delivers the event', () async {
        await arrive();
        final seen = <CorridorEventType>[];
        await engine().deliverPending((event) async {
          seen.add(event.type);
          return true;
        });
        expect(seen.last, CorridorEventType.arrived);
        expect(monitor.stops, 1);
        await engine().deliverPending((event) async => true);
        expect(monitor.stops, 1);
      });

      test(
        'a failing handler gets its chances, though nothing follows',
        () async {
          await arrive();
          var calls = 0;
          await engine().deliverPending((event) async {
            if (event.type == CorridorEventType.arrived) calls++;
            return false;
          });
          expect(calls, 3);
          expect(monitor.stops, 1);
        },
      );
    });

    group('the service, when the OS starts the app for a fence', () {
      const service = SavedService(
        callbackHandle: 7,
        updateMode: 'highAccuracy',
      );

      Future<String> startWith(
        SavedService? service, {
        bool owns = true,
      }) async {
        await engine().start(
          routes: [route],
          settings: const CorridorSettings.driving(),
          ownsService: owns,
          service: service,
        );
        return monitor.fences.keys.first;
      }

      test('starts again with what the app saved', () async {
        final id = await startWith(service);
        expect(monitor.ensured, isEmpty);
        await fence(engine(), id, true, 0);
        expect(monitor.ensured.single.callbackHandle, 7);
        expect(monitor.ensured.single.updateMode, 'highAccuracy');
      });

      test('uses what the last resume saved', () async {
        final id = await startWith(service);
        await engine().resume(
          service: const SavedService(callbackHandle: 8, updateMode: 'off'),
        );
        await engine().resume();
        await fence(engine(), id, true, 0);
        expect(monitor.ensured.single.callbackHandle, 8);
        expect(monitor.ensured.single.updateMode, 'off');
      });

      test('is left alone when the app runs it itself', () async {
        final id = await startWith(null, owns: false);
        await engine().resume(service: service);
        await fence(engine(), id, true, 0);
        expect(monitor.ensured, isEmpty);
      });

      test('is left alone with state of an older version', () async {
        final id = await startWith(service);
        final state =
            jsonDecode(store.files['state.json']!) as Map<String, Object?>;
        store.files['state.json'] = jsonEncode(state..remove('service'));
        expect(await fence(engine(), id, true, 0), isNotEmpty);
        expect(monitor.ensured, isEmpty);
      });

      test('stays off after stop and after arriving', () async {
        final id = await startWith(service);
        await engine().stop();
        await fence(engine(), id, true, 0);
        expect(monitor.ensured, isEmpty);

        await startWith(service);
        await fix(engine(), 19700);
        final end = monitor.fences.keys.firstWhere((id) => id.endsWith('/end'));
        await fence(engine(), end, true, 19990);
        expect(monitor.stops, 2);
        monitor.ensured.clear();
        await fence(engine(), end, false, 21000);
        expect(monitor.ensured, isEmpty);
      });

      test('does not cost the event when it fails', () async {
        final id = await startWith(service);
        monitor.refuseService = true;
        expect(await fence(engine(), id, true, 0), isNotEmpty);
      });
    });

    test('the handler may use the package', () async {
      await join();
      await engine().deliverPending((_) async {
        await engine().stop();
        return true;
      });
      expect(store.files, isEmpty);
    });
  });
}
