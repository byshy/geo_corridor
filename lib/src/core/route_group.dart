import 'dart:math' as math;

import 'event.dart';
import 'fence.dart';
import 'geo_point.dart';
import 'route_line.dart';
import 'settings.dart';
import 'state.dart';
import 'tracker.dart';

/// The outcome of one input.
typedef GroupStep = ({GroupState state, List<CorridorEvent> events});

/// What is remembered of every route, and which one the device is on.
class GroupState {
  const GroupState(this.routes, this.current);

  /// In the order of [RouteGroup.trackers].
  final List<TrackerState> routes;

  /// The route the device is on, or was last on. Null before it was on any.
  final int? current;

  /// The state of that route, or of the first one before there is any.
  TrackerState get shown => routes[current ?? 0];

  /// On the route also when the device left [current] and it is not clear yet
  /// whether it is on one of the others or left them all.
  CorridorStatus get status {
    if (current == null) return CorridorStatus.approaching;
    return shown.status == CorridorStatus.offRoute &&
            routes.any((route) => route.status == CorridorStatus.onRoute)
        ? CorridorStatus.onRoute
        : shown.status;
  }

  GroupState withoutInside() => GroupState([
    for (final route in routes) route.copyWith(inside: const {}),
  ], current);

  /// For the log.
  String describe() {
    String details(TrackerState s) =>
        '${s.status.name} at ${s.distance.round()} m, '
        'inside [${s.inside.join(' ')}], off votes ${s.offVotes}';
    if (routes.length == 1) return details(routes.single);
    return '${status.name}, on route $current of '
        '${[for (final (i, s) in routes.indexed) '$i: ${details(s)}'].join('; ')}';
  }

  /// A single route is saved as version 0.1.0 did, so that an update of the
  /// app does not lose it.
  Map<String, Object?> toJson() => routes.length == 1
      ? routes.single.toJson()
      : {
          'current': current,
          'routes': [for (final route in routes) route.toJson()],
        };

  factory GroupState.fromJson(Map<String, Object?> json) {
    final routes = json['routes'] as List?;
    if (routes == null) return GroupState([TrackerState.fromJson(json)], 0);
    return GroupState([
      for (final route in routes.cast<Map<String, Object?>>())
        TrackerState.fromJson(route),
    ], json['current'] as int?);
  }
}

/// Follows one or more routes as one trip: the device may take any of them.
///
/// Every route has its own [CorridorTracker] that gets all locations. This
/// decides which route counts, and turns what they say into one story. Like
/// the trackers it holds no state.
class RouteGroup {
  /// Throws an [ArgumentError] when [settings] has too few fences for the
  /// routes.
  RouteGroup(List<RouteLine> routes, this.settings)
    : trackers = [
        for (final route in routes) CorridorTracker(route, settings),
      ] {
    if (routes.isEmpty) {
      throw ArgumentError.value(routes, 'routes', 'needs at least one route');
    }
    final needed =
        settings.fencesBehind + 3 + _fewestFences * (routes.length - 1);
    if (routes.length > 1 && settings.maxActiveFences < needed) {
      throw ArgumentError(
        'CorridorSettings: maxActiveFences must be at least $needed for '
        '${routes.length} routes',
      );
    }
  }

  final CorridorSettings settings;
  final List<CorridorTracker> trackers;

  /// What a route keeps while the device is on another one.
  static const _fewestFences = 3;

  bool get _isSingle => trackers.length == 1;

  GroupState get initial => GroupState(
    List.filled(trackers.length, const TrackerState()),
    _isSingle ? 0 : null,
  );

  double lengthOf(GroupState state) =>
      trackers[state.current ?? 0].route.length;

  /// For the log.
  String describe() => [
    for (final tracker in trackers)
      'route of '
          '${tracker.route.points.length} points, '
          '${tracker.route.length.round()} m',
  ].join(', ');

  // ---- Inputs -----------------------------------------------------------

  /// The app passed a fix. Returns the same [state] when it was of no use.
  GroupStep onFix(GroupState state, LocationFix fix, DateTime now) => _step(
    state,
    fix,
    now,
    CorridorEventSource.location,
    (i, mayArrive) =>
        trackers[i].onFix(state.routes[i], fix, now, mayArrive: mayArrive),
  );

  /// The OS reported that the device entered or left the fence [key].
  GroupStep onFence(
    GroupState state,
    String key, {
    required bool entered,
    LocationFix? fix,
    required DateTime now,
  }) {
    final (owner, ownKey) = FenceKey.split(key);
    // There is one anchor for all routes.
    final isForAll = FenceKey.isAnchor(ownKey);
    return _step(state, fix, now, CorridorEventSource.geofence, (i, mayArrive) {
      final route = state.routes[i];
      if (i == owner || isForAll) {
        return trackers[i].onFence(
          route,
          ownKey,
          entered: entered,
          fix: fix,
          now: now,
          mayArrive: mayArrive,
        );
      }
      return fix == null
          ? (state: route, events: const [])
          : trackers[i].onFixOfOther(route, fix, now, mayArrive: mayArrive);
    });
  }

  // ---- Decisions --------------------------------------------------------

  GroupStep _step(
    GroupState state,
    LocationFix? givenFix,
    DateTime now,
    CorridorEventSource source,
    TrackerStep Function(int route, bool mayArrive) run,
  ) {
    if (state.status == CorridorStatus.arrived) {
      return (state: state, events: const []);
    }
    final indexes = [for (var i = 0; i < trackers.length; i++) i];
    final steps = [for (final i in indexes) run(i, true)];
    if (indexes.every((i) => identical(steps[i].state, state.routes[i]))) {
      return (state: state, events: const []);
    }
    if (_isSingle) {
      return (
        state: GroupState([steps.single.state], 0),
        events: steps.single.events,
      );
    }

    // All routes get the same fixes, so one can tell for all.
    final fix =
        givenFix != null &&
            trackers.first.isUsable(state.routes.first, givenFix, now)
        ? givenFix
        : null;
    final before = state.current;
    final wasOn = state.status == CorridorStatus.onRoute;
    List<int> having(CorridorStatus status) => [
      for (final i in indexes)
        if (steps[i].state.status == status) i,
    ];

    // Passing the end of one route while on another is not arriving.
    var arrived = having(CorridorStatus.arrived);
    var passed = const <int>[];
    if (arrived.isNotEmpty && !arrived.contains(before)) {
      final goesOn = having(CorridorStatus.onRoute).any(
        (i) =>
            (!wasOn || i == before) &&
            (fix == null || !trackers[i].isSurelyOff(fix)),
      );
      if (goesOn) {
        for (final i in arrived) {
          steps[i] = run(i, false);
        }
        passed = arrived;
        arrived = const [];
      }
    }

    final possible = arrived.isNotEmpty
        ? arrived
        : [
            for (final i in having(CorridorStatus.onRoute))
              if (!passed.contains(i)) i,
          ];
    // Fences left together are reported one after another. So a route can still
    // count as on only because its exit is yet to come: do not change to one
    // that the last location was off.
    final candidates = wasOn && arrived.isEmpty
        ? [
            for (final i in possible)
              if (steps[i].state.offVotes == 0) i,
          ]
        : possible;
    // Staying on the same one as long as possible is what keeps routes that
    // share a road from taking turns.
    final current = candidates.isEmpty || possible.contains(before)
        ? before
        : _nearest(candidates, fix);

    final next = [for (final step in steps) step.state];
    final changed = current != before;
    if (changed) {
      next[current!] = next[current].copyWith(
        lastProgress: next[current].distance,
      );
    }
    final result = _prune(GroupState(next, current));

    final events = <CorridorEvent>[];
    if (current != null) {
      final time = (fix?.timestamp ?? now).toUtc();
      final own = steps[current].events
          .where(
            (e) =>
                e.type == CorridorEventType.progress ||
                e.type == CorridorEventType.backOnRoute,
          )
          .firstOrNull;
      final previous = changed ? before : null;
      void add(
        CorridorEventType type,
        double distance, [
        double? offset,
        int? previous,
      ]) => events.add(
        _event(type, current, distance, source, time, offset, previous),
      );

      if (possible.isEmpty) {
        if (wasOn) {
          add(
            CorridorEventType.offRoute,
            result.shown.distance,
            fix == null
                ? null
                : indexes.map((i) => _offset(i, fix)).reduce(math.min),
          );
        }
      } else {
        final didArrive = arrived.isNotEmpty;
        final joined = !wasOn || changed;
        // A change that is an arrival as well is told by that event.
        if (own != null || (joined && !didArrive)) {
          add(
            state.status == CorridorStatus.offRoute
                ? CorridorEventType.backOnRoute
                : CorridorEventType.progress,
            own?.distanceMeters ?? result.shown.distance,
            own?.offsetMeters ?? (fix == null ? null : _offset(current, fix)),
            previous,
          );
        }
        if (didArrive) {
          add(
            CorridorEventType.arrived,
            result.shown.distance,
            null,
            events.isEmpty ? previous : null,
          );
        }
      }
    }
    return (state: result, events: events);
  }

  double _offset(int route, LocationFix fix) =>
      trackers[route].route.nearest(fix.point).offset;

  /// The route in [possible] closest to the device. The first one when they
  /// are too close together to tell.
  int _nearest(List<int> possible, LocationFix? fix) {
    if (fix == null) return possible.first;
    final offsets = {for (final i in possible) i: _offset(i, fix)};
    final limit = offsets.values.reduce(math.min) + settings.toleranceMeters;
    return possible.firstWhere((i) => offsets[i]! <= limit);
  }

  CorridorEvent _event(
    CorridorEventType type,
    int route,
    double distance,
    CorridorEventSource source,
    DateTime time, [
    double? offset,
    int? previous,
  ]) => CorridorEvent(
    type: type,
    source: source,
    time: time,
    distanceMeters: distance,
    routeLengthMeters: trackers[route].route.length,
    offsetMeters: offset,
    routeIndex: route,
    previousRouteIndex: previous,
  );

  // ---- Fences -----------------------------------------------------------

  /// The fences to monitor in [state], the most important first.
  List<Fence> fences(GroupState state) {
    if (_isSingle) return trackers.single.fences(state.routes.single);
    if (state.status == CorridorStatus.arrived) return const [];
    final result = <Fence>[];

    final anchor = _anchor(state);
    if (anchor != null) result.add(anchor);

    final perRoute = _routeFences(
      state,
      settings.maxActiveFences - result.length,
    );
    final order = [
      ?state.current,
      for (var i = 0; i < trackers.length; i++)
        if (i != state.current) i,
    ];
    // In turns, so that every route keeps some when the OS does not take all.
    for (var n = 0; n < settings.maxActiveFences; n++) {
      for (final i in order) {
        if (n < perRoute[i].length) result.add(_named(i, perRoute[i][n]));
      }
    }
    return result;
  }

  static Fence _named(int route, Fence fence) => Fence(
    FenceKey.ofRoute(route, fence.key),
    fence.center,
    fence.radiusMeters,
  );

  /// While on one route its fences tell where the device is. Away from all of
  /// them one anchor does: the one of the nearest route, which is the smallest.
  Fence? _anchor(GroupState state) {
    if (state.status == CorridorStatus.onRoute) return null;
    Fence? best;
    for (final (i, route) in state.routes.indexed) {
      final anchor = trackers[i].anchorOf(route);
      if (anchor != null &&
          (best == null || anchor.radiusMeters < best.radiusMeters)) {
        best = _named(i, anchor);
      }
    }
    return best;
  }

  /// Divides [total] over the routes: while the device is on some of them the
  /// others get the fewest they can do with.
  List<List<Fence>> _routeFences(GroupState state, int total) {
    final on = [
      for (final route in state.routes) route.status == CorridorStatus.onRoute,
    ];
    final preferred = on.where((is_) => is_).length;
    var sharing = preferred == 0 ? on.length : preferred;
    var left = total - _fewestFences * (on.length - sharing);
    return [
      for (final (i, route) in state.routes.indexed)
        if (preferred > 0 && !on[i])
          _window(i, route, _fewestFences)
        else
          () {
            final share = (left / sharing).ceil();
            left -= share;
            sharing--;
            return _window(i, route, share);
          }(),
    ];
  }

  List<Fence> _window(int i, TrackerState route, int limit) =>
      trackers[i].routeFences(
        route,
        limit,
        // With few fences the ones ahead matter more.
        behindOnRoute: math.min(settings.fencesBehind, (limit - 1) ~/ 3),
        behindAway: 0,
      );

  /// Forgets fences that are no longer monitored: their exit never comes.
  GroupState _prune(GroupState state) {
    if (state.status == CorridorStatus.arrived) return state;
    final keys = {for (final fence in fences(state)) fence.key};
    return GroupState([
      for (final (i, route) in state.routes.indexed)
        route.copyWith(
          inside: {
            for (final key in route.inside)
              if (keys.contains(FenceKey.ofRoute(i, key))) key,
          },
        ),
    ], state.current);
  }
}
