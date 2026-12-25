import 'dart:convert';
import 'dart:developer';

import 'event.dart';
import 'fence.dart';
import 'geo_point.dart';
import 'log.dart';
import 'ports.dart';
import 'route_group.dart';
import 'route_line.dart';
import 'settings.dart';
import 'state.dart';

/// Where the device is on the active route.
class CorridorProgress {
  const CorridorProgress({
    required this.status,
    required this.distanceMeters,
    required this.routeLengthMeters,
    required this.activeFences,
    required this.isFullyMonitored,
    required this.detectionMeters,
    required this.routeIndex,
  });

  final CorridorStatus status;

  /// The route the device is on, or was last on: its place in the list given to
  /// `start`. The distances are along this one. Null while there are several and
  /// the device has not been on any yet; the distances are then of the first.
  final int? routeIndex;

  /// How far along the route the device is, or was last on it.
  final double distanceMeters;
  final double routeLengthMeters;

  /// How many geofences are registered for the route now.
  final int activeFences;

  /// False when the OS refused some of the geofences, for example because the
  /// permission is missing or the app uses too many itself. They are tried
  /// again later.
  final bool isFullyMonitored;

  /// Roughly how far from the line leaving the route is noticed: the
  /// tolerance while the app passes locations, else the size of a geofence.
  final double detectionMeters;

  double get remainingMeters => routeLengthMeters - distanceMeters;
  double get fraction => distanceMeters / routeLengthMeters;

  @override
  String toString() =>
      'CorridorProgress(${status.name}, ${distanceMeters.round()} of '
      '${routeLengthMeters.round()} m, $activeFences fences'
      '${routeIndex == null ? '' : ', route $routeIndex'})';
}

class CorridorException implements Exception {
  const CorridorException(this.message);
  final String message;

  @override
  String toString() => 'CorridorException: $message';
}

/// The route or routes being followed. Written once, when it starts.
class _Session {
  _Session(this.uid, this.slot, this.ownsService, this.settings, this.routes)
    : group = RouteGroup([
        for (final points in routes) RouteLine(points),
      ], settings);

  /// Different for every start.
  final int uid;

  /// Part of the fence ids, so an event of the previous route is recognised.
  /// Few different values, because the OS plugin remembers every id it saw.
  final int slot;
  final bool ownsService;
  final CorridorSettings settings;
  final List<List<GeoPoint>> routes;
  final RouteGroup group;

  static const slots = 8;

  String idOf(String key) => '${CorridorEngine.idPrefix}$slot/$key';

  String encode() => jsonEncode({
    'version': 1,
    'uid': uid,
    'slot': slot,
    'ownsService': ownsService,
    'settings': settings.toJson(),
    'routes': [for (final points in routes) _flat(points)],
  });

  static List<double> _flat(List<GeoPoint> points) => [
    for (final p in points) ...[p.latitude, p.longitude],
  ];

  static List<GeoPoint> _points(Object? json) {
    final flat = (json! as List).cast<num>();
    return [
      for (var i = 0; i < flat.length; i += 2)
        GeoPoint(flat[i].toDouble(), flat[i + 1].toDouble()),
    ];
  }

  static _Session decode(Map<String, Object?> json) {
    // Version 0.1.0 saved its only route as `route`.
    final saved = json['routes'] as List? ?? [json['route']];
    return _Session(
      json['uid']! as int,
      json['slot']! as int,
      json['ownsService']! as bool,
      CorridorSettings.fromJson(json['settings']! as Map<String, Object?>),
      [for (final points in saved) _points(points)],
    );
  }
}

/// What changes with every event.
class _Record {
  _Record(this.uid, this.group);

  final int uid;
  GroupState group;

  /// Keys of the fences that are, or may be, registered.
  Set<String> active = {};

  /// False from before the fences are changed until it is known how that went.
  /// Still false when loaded means the app was killed in between.
  bool settled = true;

  /// Whether the OS took every fence, and when it last did not.
  int? refusedAtMs;

  /// How the service was last started. Null when the app does that itself, and
  /// in state saved by 0.2.1 or older.
  SavedService? service;

  /// The last fix the app itself passed.
  int? appFixMs;

  /// Events the background handler has not finished yet.
  List<_Pending> pending = [];
  int nextPendingId = 0;

  String encode() => jsonEncode({
    'uid': uid,
    'tracker': group.toJson(),
    'active': active.toList(),
    'settled': settled,
    'refusedAtMs': refusedAtMs,
    'service': service?.toJson(),
    'appFixMs': appFixMs,
    'pending': [
      for (final p in pending)
        {'id': p.id, 'attempts': p.attempts, 'event': p.event.toJson()},
    ],
    'nextPendingId': nextPendingId,
  });

  static _Record decode(Map<String, Object?> json) =>
      _Record(
          json['uid']! as int,
          GroupState.fromJson(json['tracker']! as Map<String, Object?>),
        )
        ..active = (json['active']! as List).cast<String>().toSet()
        ..settled = json['settled']! as bool
        ..refusedAtMs = json['refusedAtMs'] as int?
        ..service = SavedService.fromJson(
          json['service'] as Map<String, Object?>?,
        )
        ..appFixMs = json['appFixMs'] as int?
        ..pending = [
          for (final p
              in (json['pending']! as List).cast<Map<String, Object?>>())
            _Pending(
              p['id']! as int,
              p['attempts']! as int,
              CorridorEvent.fromJson(p['event']! as Map<String, Object?>),
            ),
        ]
        ..nextPendingId = json['nextPendingId']! as int;
}

class _Pending {
  _Pending(this.id, this.attempts, this.event);
  final int id;
  int attempts;
  final CorridorEvent event;
}

/// Connects the decisions of [RouteGroup] to the OS and to storage. Safe
/// to use from several isolates at once, each with its own instance.
class CorridorEngine {
  CorridorEngine(this._store, this._monitor, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final CorridorStore _store;
  final FenceMonitor _monitor;
  final DateTime Function() _clock;

  static const idPrefix = 'geo_corridor/';
  static const _routeFile = 'route.json';
  static const _stateFile = 'state.json';

  static const _retryRefused = Duration(seconds: 30);
  static const _maxPending = 50;
  static const _maxAttempts = 3;

  _Session? _cached;

  // ---- Operations -------------------------------------------------------

  /// Replaces the active routes, if any.
  Future<List<CorridorEvent>> start({
    required List<List<GeoPoint>> routes,
    required CorridorSettings settings,
    required bool ownsService,
    SavedService? service,
    LocationFix? fix,
  }) => _store.exclusive(() async {
    final previous = await _load();
    if (previous != null) await _removeFences(previous.$1, previous.$2);

    final nowMs = _clock().millisecondsSinceEpoch;
    final session = _Session(
      nowMs == previous?.$1.uid ? nowMs + 1 : nowMs,
      ((previous?.$1.slot ?? -1) + 1) % _Session.slots,
      ownsService,
      settings,
      routes,
    );
    await _store.write(_routeFile, session.encode());
    _cached = session;

    final record = _Record(session.uid, session.group.initial)
      ..service = service;
    var events = const <CorridorEvent>[];
    if (fix != null) {
      final step = session.group.onFix(record.group, fix, _clock());
      record.group = step.state;
      events = step.events;
    }
    corridorLog(
      () =>
          'start: ${session.group.describe()}, slot ${session.slot}, '
          'ownsService=$ownsService, settings=${settings.toJson()}, '
          'from ${_fixText(fix)}${_stepText(record, events)}',
    );
    await _apply(session, record, probe: fix == null);
    if (record.active.isEmpty &&
        record.group.status != CorridorStatus.arrived) {
      await _clear();
      throw const CorridorException(
        'The OS refused every geofence. Check that location permission is '
        'granted "always", location is on, and that the app does not use all '
        'geofences itself.',
      );
    }
    return events;
  });

  /// Registers every fence again, for when the OS may have lost them. Returns
  /// null without an active route. [service] is how the app just started it, which
  /// replaces the saved one.
  Future<CorridorProgress?> resume({
    SavedService? service,
  }) => _store.exclusive(() async {
    final loaded = await _load();
    if (loaded == null) return null;
    final (session, record) = loaded;
    corridorLog(
      () =>
          'resume: ${record.group.status.name}, registered before: '
          '${_keys(record.active)}, settled=${record.settled}',
    );
    if (record.group.status == CorridorStatus.arrived) {
      // Killed right when it arrived: finish cleaning up.
      if (record.active.isNotEmpty) await _apply(session, record);
    } else {
      // The device may have gone anywhere. The fences tell again which it is in.
      record
        ..settled = false
        ..refusedAtMs = null
        ..service = service ?? record.service
        ..group = record.group.withoutInside();
      await _apply(session, record, probe: true);
    }
    return _progress(session, record);
  });

  Future<CorridorProgress?> current() => _store.exclusive(() async {
    final loaded = await _load();
    return loaded == null ? null : _progress(loaded.$1, loaded.$2);
  });

  Future<void> stop() => _store.exclusive(() async {
    final loaded = await _load();
    if (loaded == null) return;
    final (session, record) = loaded;
    corridorLog(() => 'stop: was ${record.group.status.name}');
    final wasRunning = record.group.status != CorridorStatus.arrived;
    await _removeFences(session, record);
    await _clear();
    if (session.ownsService && wasRunning) await _monitor.stopService();
  });

  Future<List<CorridorEvent>> addLocation(LocationFix fix) =>
      _store.exclusive(() async {
        final loaded = await _load();
        if (loaded == null) return const [];
        final (session, record) = loaded;
        if (record.group.status == CorridorStatus.arrived) return const [];
        final step = session.group.onFix(record.group, fix, _clock());
        if (identical(step.state, record.group)) {
          corridorLog(() => 'location ignored: ${_fixText(fix)}');
          return const [];
        }
        record
          ..group = step.state
          ..appFixMs = fix.timestamp.millisecondsSinceEpoch;
        corridorLog(
          () => 'location: ${_fixText(fix)}${_stepText(record, step.events)}',
        );
        await _apply(session, record);
        return step.events;
      });

  static bool ownsFence(String id) => id.startsWith(idPrefix);

  /// Handles a fence event of the OS. The events are also kept until
  /// [deliverPending] has passed them on.
  Future<List<CorridorEvent>> onFence(
    String id, {
    required bool entered,
    LocationFix? fix,
  }) => _store.exclusive(() async {
    String what() => '${entered ? 'entered' : 'left'} $id, ${_fixText(fix)}';
    final loaded = await _load();
    if (loaded == null) {
      corridorLog(() => 'fence ignored, no active route: ${what()}');
      return const [];
    }
    final (session, record) = loaded;
    await _ensureService(session, record);
    final prefix = session.idOf('');
    if (!id.startsWith(prefix)) {
      corridorLog(() => 'fence ignored, of an earlier route: ${what()}');
      return const [];
    }
    final key = id.substring(prefix.length);
    if (!record.active.contains(key)) {
      corridorLog(() => 'fence ignored, no longer registered: ${what()}');
      return const [];
    }

    final step = session.group.onFence(
      record.group,
      key,
      entered: entered,
      fix: fix,
      now: _clock(),
    );
    record.group = step.state;
    corridorLog(() => 'fence: ${what()}${_stepText(record, step.events)}');
    for (final event in step.events) {
      record.pending.add(_Pending(record.nextPendingId++, 0, event));
    }
    if (record.pending.length > _maxPending) {
      record.pending.removeRange(0, record.pending.length - _maxPending);
    }
    await _apply(session, record);
    return step.events;
  });

  /// Only for a service that the package may also stop. Under the lock, so it
  /// cannot start again after [stop] or arriving.
  Future<void> _ensureService(_Session session, _Record record) async {
    final service = record.service;
    if (service == null ||
        !session.ownsService ||
        record.group.status == CorridorStatus.arrived) {
      return;
    }
    try {
      await _monitor.ensureService(service);
    } catch (error) {
      // The event still counts without it.
      corridorLog(() => 'the service could not be started again: $error');
    }
  }

  /// Passes events to [handler] one at a time. One that fails is tried again
  /// with the next event, up to three times in all.
  ///
  /// [handler] runs outside the lock, so it may use the package itself.
  Future<void> deliverPending(
    Future<bool> Function(CorridorEvent event) handler,
  ) async {
    var after = -1;
    while (true) {
      final next = await _store.exclusive(() async {
        final record = (await _load())?.$2;
        if (record == null) return null;
        final next = record.pending.where((p) => p.id > after).firstOrNull;
        // After arriving no event will follow to try the failed ones again.
        return next == null && record.group.status == CorridorStatus.arrived
            ? record.pending.firstOrNull
            : next;
      });
      if (next == null) return;
      after = next.id;

      var done = false;
      try {
        done = await handler(next.event);
      } catch (error, stack) {
        corridorLog(() => 'handler threw: $error');
        log(
          'The handler failed for $next',
          name: 'geo_corridor',
          error: error,
          stackTrace: stack,
        );
      }
      await _store.exclusive(() async {
        final record = (await _load())?.$2;
        final stored = record?.pending
            .where((p) => p.id == next.id && p.event.time == next.event.time)
            .firstOrNull;
        if (record == null || stored == null) return;
        stored.attempts++;
        corridorLog(
          () =>
              'handler ${done ? 'finished' : 'failed'} for '
              '${stored.event.type.name}, attempt ${stored.attempts}',
        );
        if (done || stored.attempts >= _maxAttempts) {
          record.pending.remove(stored);
        }
        await _store.write(_stateFile, record.encode());
      });
    }
  }

  // ---- Fences -----------------------------------------------------------

  /// Makes the OS monitor what the state asks for, and saves it.
  Future<void> _apply(
    _Session session,
    _Record record, {
    bool probe = false,
  }) async {
    final wanted = session.group.fences(record.group);
    final wantedKeys = {for (final fence in wanted) fence.key};
    final nowMs = _clock().millisecondsSinceEpoch;
    final refusedAt = record.refusedAtMs;
    final mayRetry =
        refusedAt == null ||
        (nowMs - refusedAt).abs() >= _retryRefused.inMilliseconds;

    final surplus = record.active.difference(wantedKeys);
    // Interrupted before: nobody knows which are registered. Adding one that
    // is already there does no harm.
    final missing = [
      for (final fence in wanted)
        if (!record.settled || !record.active.contains(fence.key)) fence,
    ];
    final again = {
      for (final fence in missing)
        if (record.active.contains(fence.key)) fence.key,
    };
    final changes = surplus.isNotEmpty || (missing.isNotEmpty && mayRetry);

    if (changes || !record.settled) {
      record
        ..active = {...record.active, ...wantedKeys}
        ..settled = false;
      await _store.write(_stateFile, record.encode());

      // Remove first: iOS has no room for both.
      for (final key in surplus) {
        if (await _monitor.remove(session.idOf(key))) {
          record.active.remove(key);
        }
      }
      if (missing.isNotEmpty) {
        final added = await _monitor.add(
          missing,
          session.idOf,
          probes: {
            // A fast device can be out of its anchor before the OS first
            // looks. Unreported, the window would never follow it.
            ...missing
                .map((f) => f.key)
                .where((key) => FenceKey.isAnchor(FenceKey.split(key).$2)),
            if (probe)
              ...missing
                  .map((f) => f.key)
                  .where(
                    (key) =>
                        FenceKey.routeIndex(FenceKey.split(key).$2) != null,
                  )
                  .take(1),
          },
          again: again,
        );
        record.active.removeAll({
          for (final fence in missing)
            if (!added.contains(fence.key)) fence.key,
        });
        record.refusedAtMs = added.length == missing.length ? null : nowMs;
      }
      record.settled = true;
      corridorLog(
        () =>
            'geofences: removed ${_keys(surplus)}, added '
            '${_keys(missing.map((f) => f.key).where(record.active.contains))}'
            '${record.refusedAtMs == null ? '' : ', THE OS REFUSED SOME'}, '
            'registered ${_keys(record.active)}',
      );
    }
    if (record.group.status == CorridorStatus.arrived && session.ownsService) {
      // Before the write: if the app is killed in between, resume does it again.
      await _monitor.stopService();
    }
    await _store.write(_stateFile, record.encode());
  }

  Future<void> _removeFences(_Session session, _Record record) async {
    for (final key in record.active) {
      await _monitor.remove(session.idOf(key));
    }
  }

  // ---- Log --------------------------------------------------------------

  static String _keys(Iterable<String> keys) => '[${keys.join(' ')}]';

  String _fixText(LocationFix? fix) {
    if (fix == null) return 'no location';
    final age = _clock().difference(fix.timestamp).inMilliseconds / 1000;
    return '${fix.point.latitude.toStringAsFixed(6)},'
        '${fix.point.longitude.toStringAsFixed(6)} '
        '±${fix.accuracyMeters?.round() ?? '?'} m, '
        '${age.toStringAsFixed(1)} s old';
  }

  static String _stepText(_Record record, List<CorridorEvent> events) {
    return ' -> ${record.group.describe()}, '
        'events ${_keys(events.map((e) => e.type.name))}';
  }

  // ---- Storage ----------------------------------------------------------

  Future<(_Session, _Record)?> _load() async {
    final saved = await _store.read(_stateFile);
    if (saved == null) return null;
    try {
      final record = _Record.decode(jsonDecode(saved) as Map<String, Object?>);
      var session = _cached;
      if (session?.uid != record.uid) {
        final route = await _store.read(_routeFile);
        if (route == null) return null;
        session = _Session.decode(jsonDecode(route) as Map<String, Object?>);
        // Killed while starting a new route: the old one is gone.
        if (session.uid != record.uid) return null;
        _cached = session;
      }
      return (session!, record);
    } catch (error, stack) {
      corridorLog(() => 'saved state cannot be read: $error');
      log(
        'Ignoring saved state that cannot be read',
        name: 'geo_corridor',
        error: error,
        stackTrace: stack,
      );
      return null;
    }
  }

  Future<void> _clear() async {
    _cached = null;
    await _store.delete(_stateFile);
    await _store.delete(_routeFile);
  }

  CorridorProgress _progress(_Session session, _Record record) {
    final appFix = record.appFixMs;
    final hasAppFix =
        appFix != null &&
        _clock().millisecondsSinceEpoch - appFix <
            const Duration(minutes: 1).inMilliseconds;
    final wanted = session.group.fences(record.group);
    return CorridorProgress(
      status: record.group.status,
      routeIndex: record.group.current,
      distanceMeters: record.group.shown.distance,
      routeLengthMeters: session.group.lengthOf(record.group),
      activeFences: record.active.length,
      isFullyMonitored: wanted.every((f) => record.active.contains(f.key)),
      detectionMeters: hasAppFix
          ? session.settings.toleranceMeters
          : session.settings.fenceRadiusMeters,
    );
  }
}
