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
  bool refuseRemovals = false;

  @override
  Future<Set<String>> add(
    List<Fence> fences,
    String Function(String key) idOf, {
    String? probe,
  }) async {
    adds++;
    lastProbe = probe;
    final added = <String>{};
    for (final fence in fences) {
      final id = idOf(fence.key);
      if (!this.fences.containsKey(id) && this.fences.length >= limit) break;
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
    route: route,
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
    expect(monitor.stops, 1);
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
