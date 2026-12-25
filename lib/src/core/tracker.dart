import 'dart:math' as math;

import 'event.dart';
import 'fence.dart';
import 'geo_point.dart';
import 'route_line.dart';
import 'settings.dart';
import 'state.dart';

/// The outcome of one input.
typedef TrackerStep = ({TrackerState state, List<CorridorEvent> events});

/// Decides where the device is on the route and which fences to monitor.
///
/// Holds no state and does nothing itself: the same state and input always
/// give the same outcome.
class CorridorTracker {
  CorridorTracker(this.route, this.settings)
    : _lastIndex = (route.length / settings.fenceSpacingMeters).ceil() {
    _nearEnd = math.max(
      route.length / 2,
      route.length -
          settings.arrivalRadiusMeters -
          2 * settings.fenceSpacingMeters,
    );
    _endIsApart =
        route.nearest(route.end, to: _nearEnd).offset >
        2 * settings.arrivalRadiusMeters;
  }

  final RouteLine route;
  final CorridorSettings settings;

  /// The last route fence, at the end of the route. The arrival fence there is
  /// a separate one, so that the two never leave a gap.
  final int _lastIndex;

  /// From this distance on the device is close to the end of the route.
  late final double _nearEnd;

  /// Whether being at the end means the route is done. Not so for a round
  /// trip, which starts there as well.
  late final bool _endIsApart;

  /// A fence says less about where the device is than a fix this recent.
  static const _recentFix = Duration(minutes: 1);

  static const _maxAnchorRadius = 1000.0;

  /// Accuracy assumed for a fix that does not say.
  static const _unknownAccuracy = 50.0;

  /// Fixes in a row that are enough when geofences report them far off the
  /// route. Not one: a phone can be wrong once, also when it claims precision.
  static const _farOffConfirmations = 2;

  // ---- Inputs -----------------------------------------------------------

  /// The app passed a fix. Without [mayArrive] the device is not at the end
  /// of its trip, also when it is at the end of this route.
  TrackerStep onFix(
    TrackerState state,
    LocationFix fix,
    DateTime now, {
    bool mayArrive = true,
  }) {
    final last = state.lastFixMs;
    if (state.status == CorridorStatus.arrived ||
        !isUsable(state, fix, now) ||
        fix.timestamp.millisecondsSinceEpoch == last) {
      return (state: state, events: const []);
    }
    final events = <CorridorEvent>[];
    final next = _applyFix(
      state,
      fix,
      CorridorEventSource.location,
      events,
      leftLastFence: false,
      mayArrive: mayArrive,
    );
    return (state: _prune(next), events: events);
  }

  /// The OS reported [fix] with a fence of another route.
  TrackerStep onFixOfOther(
    TrackerState state,
    LocationFix fix,
    DateTime now, {
    bool mayArrive = true,
  }) {
    // Several fences can report the same fix: that is one sign of being off.
    if (state.status == CorridorStatus.arrived ||
        !isUsable(state, fix, now) ||
        fix.timestamp.millisecondsSinceEpoch == state.lastFixMs) {
      return (state: state, events: const []);
    }
    final events = <CorridorEvent>[];
    final accuracy = fix.accuracyMeters ?? _unknownAccuracy;
    final next = _applyFix(
      state,
      fix,
      CorridorEventSource.geofence,
      events,
      leftLastFence:
          state.inside.isEmpty && accuracy <= settings.fenceRadiusMeters,
      // It says where the other route is, so it has to be good to join this.
      trustRoughFix: false,
      mayArrive: mayArrive,
    );
    return (state: _prune(next), events: events);
  }

  /// Whether [fix] is too far from the route to be on it, its accuracy
  /// considered.
  bool isSurelyOff(LocationFix fix) =>
      route.nearest(fix.point).offset -
          math.max(0.0, fix.accuracyMeters ?? _unknownAccuracy) >
      settings.toleranceMeters;

  /// The OS reported that the device entered or left the fence [key].
  TrackerStep onFence(
    TrackerState state,
    String key, {
    required bool entered,
    LocationFix? fix,
    required DateTime now,
    bool mayArrive = true,
  }) {
    if (state.status == CorridorStatus.arrived) {
      return (state: state, events: const []);
    }
    final events = <CorridorEvent>[];
    var next = state;

    final isAnchor = FenceKey.isAnchor(key);
    if (!isAnchor) {
      final inside = {...state.inside};
      entered ? inside.add(key) : inside.remove(key);
      next = next.copyWith(inside: inside);
    }
    final leftLastFence = !isAnchor && !entered && next.inside.isEmpty;

    if (fix != null && isUsable(state, fix, now)) {
      next = _applyFix(
        next,
        fix,
        CorridorEventSource.geofence,
        events,
        leftLastFence: leftLastFence,
        leftAnchor: isAnchor && !entered,
        trustRoughFix:
            entered && !isAnchor && _centerOf(key) <= _reachable(next),
        mayArrive: mayArrive,
      );
    } else if (!isAnchor &&
        // A recent fix that was off the route agrees with leaving it.
        (!_hasRecentFix(state, now) || (leftLastFence && state.offVotes > 0))) {
      next = _applyFenceOnly(
        next,
        key,
        entered: entered,
        leftLastFence: leftLastFence,
        now: now,
        events: events,
      );
    }

    // Entering the last fence is an arrival also without a precise location:
    // with the app closed nothing else will come.
    if (mayArrive &&
        entered &&
        key == FenceKey.arrival &&
        next.status != CorridorStatus.arrived &&
        _mayArrive(next.distance)) {
      next = _arrive(
        next,
        CorridorEventSource.geofence,
        fix?.timestamp ?? now,
        events,
      );
    }
    return (state: _prune(next), events: events);
  }

  /// Forgets fences that are no longer monitored: their exit never comes.
  TrackerState _prune(TrackerState state) {
    final keys = fences(state).map((fence) => fence.key).toSet();
    return state.copyWith(inside: state.inside.intersection(keys));
  }

  // ---- Decisions --------------------------------------------------------

  /// Null also when the clock was set back since: otherwise every fix would
  /// look old until it has caught up.
  int? _lastFix(TrackerState state, DateTime now) {
    final last = state.lastFixMs;
    final limit = now.add(settings.maxFixAge).millisecondsSinceEpoch;
    return last == null || last > limit ? null : last;
  }

  bool _hasRecentFix(TrackerState state, DateTime now) {
    final last = _lastFix(state, now);
    return last != null &&
        now.millisecondsSinceEpoch - last < _recentFix.inMilliseconds;
  }

  // Several fences can report the same fix, so an equal time is fine.
  bool isUsable(TrackerState state, LocationFix fix, DateTime now) {
    final last = _lastFix(state, now);
    return fix.point.isValid &&
        now.difference(fix.timestamp).abs() <= settings.maxFixAge &&
        (last == null || fix.timestamp.millisecondsSinceEpoch >= last);
  }

  TrackerState _applyFix(
    TrackerState state,
    LocationFix fix,
    CorridorEventSource source,
    List<CorridorEvent> events, {
    required bool leftLastFence,
    bool leftAnchor = false,
    bool trustRoughFix = true,
    bool mayArrive = true,
  }) {
    var next = state.copyWith(lastFixMs: fix.timestamp.millisecondsSinceEpoch);
    final time = fix.timestamp.toUtc();
    final wasOn = state.status == CorridorStatus.onRoute;

    final accuracy = math.max(0.0, fix.accuracyMeters ?? _unknownAccuracy);
    // How far back a match may be without meaning the device turned around.
    final slack = settings.toleranceMeters + math.min(accuracy, 200);

    final match = wasOn
        ? _matchNear(fix.point, state.distance, slack, to: _reachable(state))
        : _matchAnywhere(
            fix.point,
            state.distance,
            slack,
            to: _reachable(state),
          );

    if (match.offset <= settings.toleranceMeters) {
      return _onRoute(
        next,
        match,
        source,
        time,
        events,
        slack: slack,
        mayArrive: mayArrive,
      );
    }

    final surelyOff = match.offset - accuracy > settings.toleranceMeters;

    if (wasOn) {
      if (!surelyOff) {
        // Cannot tell. The order in which fences are reported is not fixed, so
        // the last one can be left just before the next one is entered. Only
        // believe that over a fix when the fix says even less.
        if (leftLastFence && accuracy > settings.fenceRadiusMeters) {
          return _offRoute(next, fix.point, match, slack, source, time, events);
        }
        return _moveTo(next, match, slack, source, time, events);
      }
      // Several fences can report the same fix: that is one sign of being off.
      if (next.lastFixMs != state.lastFixMs) {
        next = next.copyWith(offVotes: state.offVotes + 1);
      }
      // With the app closed only a few fixes come during a detour, and iOS can
      // report leaving the last fence too late or never.
      final farOff =
          source == CorridorEventSource.geofence &&
          match.offset - accuracy >
              settings.toleranceMeters + settings.fenceRadiusMeters;
      final needed = farOff
          ? math.min(_farOffConfirmations, settings.offRouteConfirmations)
          : settings.offRouteConfirmations;
      if (leftLastFence || next.offVotes >= needed) {
        return _offRoute(next, fix.point, match, slack, source, time, events);
      }
      return next;
    }
    // With the app closed there may be no better fix than this one. Together
    // with entering a fence of the route it is enough, but not with one at the
    // end of a loop that has yet to be started.
    if (trustRoughFix &&
        source == CorridorEventSource.geofence &&
        !surelyOff &&
        accuracy <= settings.fenceRadiusMeters) {
      return _onRoute(
        next,
        match,
        source,
        time,
        events,
        slack: slack,
        mayArrive: mayArrive,
      );
    }
    return _follow(next, fix.point, match, moved: leftAnchor);
  }

  /// Where on the route the center of fence [key] is.
  double _centerOf(String key) {
    final index = FenceKey.routeIndex(key);
    return index == null
        ? route.length
        : math.min(index * settings.fenceSpacingMeters, route.length);
  }

  TrackerState _applyFenceOnly(
    TrackerState state,
    String key, {
    required bool entered,
    required bool leftLastFence,
    required DateTime now,
    required List<CorridorEvent> events,
  }) {
    const source = CorridorEventSource.geofence;
    final time = now.toUtc();
    if (leftLastFence && state.status == CorridorStatus.onRoute) {
      events.add(_event(CorridorEventType.offRoute, state, source, time));
      return state.copyWith(status: CorridorStatus.offRoute, offVotes: 0);
    }
    final index = FenceKey.routeIndex(key);
    if (!entered || index == null) return state;

    // All that is known is that the device is somewhere in this fence.
    final center = _centerOf(key);
    if (center > _reachable(state)) return state;
    final along = math.max(
      math.max(0.0, center - settings.fenceRadiusMeters),
      math.min(
        state.distance,
        math.min(route.length, center + settings.fenceRadiusMeters),
      ),
    );
    return _onRoute(state, RouteMatch(along, -1), source, time, events);
  }

  /// [match] with a negative offset means the offset is not known.
  TrackerState _onRoute(
    TrackerState state,
    RouteMatch match,
    CorridorEventSource source,
    DateTime time,
    List<CorridorEvent> events, {
    double slack = 0,
    bool mayArrive = true,
  }) {
    final offset = match.offset < 0 ? null : match.offset;
    final previous = state.status;
    var next = state
        .copyWith(status: CorridorStatus.onRoute, offVotes: 0)
        .withAnchor(null, 0);

    if (previous == CorridorStatus.onRoute) {
      next = _moveTo(next, match, slack, source, time, events);
    } else {
      next = next.copyWith(
        distance: match.along,
        windowCenter: match.along,
        lastProgress: match.along,
      );
      events.add(
        _event(
          previous == CorridorStatus.approaching
              ? CorridorEventType.progress
              : CorridorEventType.backOnRoute,
          next,
          source,
          time,
          offset,
        ),
      );
    }

    final toEnd = route.length - next.distance;
    if (mayArrive &&
        offset != null &&
        toEnd <= settings.arrivalRadiusMeters &&
        _mayArrive(next.distance)) {
      return _arrive(next, source, time, events);
    }
    return next;
  }

  TrackerState _moveTo(
    TrackerState state,
    RouteMatch match,
    double slack,
    CorridorEventSource source,
    DateTime time,
    List<CorridorEvent> events,
  ) {
    // Standing still must not look like going back, nor the turning point of a
    // route that goes out and back along one road.
    final back = state.distance - match.along;
    final along = back > 0 && back <= slack ? state.distance : match.along;
    final offset = match.offset < 0 ? null : match.offset;
    var next = state.copyWith(distance: along, windowCenter: along);
    if ((along - state.lastProgress).abs() >= settings.progressIntervalMeters) {
      next = next.copyWith(lastProgress: along);
      events.add(
        _event(CorridorEventType.progress, next, source, time, offset),
      );
    }
    return next;
  }

  TrackerState _offRoute(
    TrackerState state,
    GeoPoint point,
    RouteMatch match,
    double slack,
    CorridorEventSource source,
    DateTime time,
    List<CorridorEvent> events,
  ) {
    final next = state.copyWith(status: CorridorStatus.offRoute, offVotes: 0);
    events.add(
      _event(CorridorEventType.offRoute, next, source, time, match.offset),
    );
    return _follow(
      next,
      point,
      _matchAnywhere(point, next.distance, slack, to: _reachable(next)),
    );
  }

  /// The device is away from the route: put the fences where it would most
  /// likely join, and one around the device to notice when it moves on.
  TrackerState _follow(
    TrackerState state,
    GeoPoint point,
    RouteMatch match, {
    bool moved = false,
  }) {
    final next = state.copyWith(windowCenter: match.along);
    final anchor = state.anchor;
    if (!moved &&
        anchor != null &&
        anchor.distanceTo(point) < state.anchorRadius * 0.8) {
      // Moving the window only together with the anchor keeps fixes that
      // arrive every second from replacing fences every second.
      return state;
    }
    return next.withAnchor(
      point,
      (match.offset / 2).clamp(settings.fenceRadiusMeters, _maxAnchorRadius),
    );
  }

  TrackerState _arrive(
    TrackerState state,
    CorridorEventSource source,
    DateTime time,
    List<CorridorEvent> events,
  ) {
    final next = state
        .copyWith(
          status: CorridorStatus.arrived,
          distance: route.length,
          inside: const {},
        )
        .withAnchor(null, 0);
    events.add(_event(CorridorEventType.arrived, next, source, time.toUtc()));
    return next;
  }

  /// Keeps a round trip from ending where it starts.
  bool _mayArrive(double distance) => _endIsApart || distance >= _nearEnd;

  /// How far along the route the device can be by now. The end of a round trip
  /// is next to its start: near the start that must not look like the end.
  double _reachable(TrackerState state) {
    if (_endIsApart) return route.length;
    // Not following it yet, so about to start it.
    if (state.status == CorridorStatus.approaching) return _nearEnd;
    final zone = math.min(2 * settings.arrivalRadiusMeters, route.length / 4);
    return state.distance < zone ? route.length - zone : route.length;
  }

  // ---- Matching ---------------------------------------------------------

  /// For a device on the route: only looks near where it was, so that a route
  /// crossing itself does not make it jump.
  RouteMatch _matchNear(
    GeoPoint point,
    double distance,
    double slack, {
    required double to,
  }) {
    final reach = settings.maxActiveFences * settings.fenceSpacingMeters;
    return _choose(
      point,
      distance,
      slack,
      distance - reach,
      math.min(distance + reach, to),
    );
  }

  /// For a device that left the route and can join it anywhere.
  RouteMatch _matchAnywhere(
    GeoPoint point,
    double distance,
    double slack, {
    required double to,
  }) => _choose(point, distance, slack, 0, to);

  RouteMatch _choose(
    GeoPoint point,
    double distance,
    double slack,
    double from,
    double to,
  ) {
    final passes = route.passes(
      point,
      within: settings.toleranceMeters,
      from: from,
      to: to,
    );
    if (passes.isEmpty) return route.nearest(point, from: from, to: to);
    // Of several passes (out and back along one road, a crossing) take the one
    // that needs the least travel, and one behind the device only if there is
    // none ahead: people follow a route forwards.
    double cost(RouteMatch match) {
      final moved = match.along - distance;
      if (moved >= 0) return moved;
      return -moved <= slack ? -moved : route.length - moved;
    }

    return passes.reduce((a, b) => cost(b) < cost(a) ? b : a);
  }

  // ---- Fences -----------------------------------------------------------

  /// The fences to monitor in [state], the most important first.
  List<Fence> fences(TrackerState state) {
    if (state.status == CorridorStatus.arrived) return const [];
    final anchor = anchorOf(state);
    return [
      ?anchor,
      ...routeFences(
        state,
        settings.maxActiveFences - (anchor == null ? 0 : 1),
        behindOnRoute: settings.fencesBehind,
        behindAway: settings.fencesBehind,
      ),
    ];
  }

  /// The fence around a device that is away from the route.
  Fence? anchorOf(TrackerState state) {
    final anchor = state.anchor;
    return anchor == null
        ? null
        : Fence(
            FenceKey.anchor(state.anchorGeneration),
            anchor,
            state.anchorRadius,
          );
  }

  /// At most [limit] fences on the route, the most important first. On the
  /// route [behindOnRoute] of them stay behind the device, away from it at
  /// least [behindAway].
  List<Fence> routeFences(
    TrackerState state,
    int limit, {
    required int behindOnRoute,
    required int behindAway,
  }) {
    final result = <Fence>[];
    final spacing = settings.fenceSpacingMeters;
    final center = (state.windowCenter / spacing).round().clamp(0, _lastIndex);
    if (math.max(center * spacing, state.windowCenter) >= _nearEnd) {
      result.add(
        Fence(FenceKey.arrival, route.end, settings.arrivalRadiusMeters),
      );
    }

    final slots = limit - result.length;
    // Away from the route it can be joined on either side of the center.
    final behind = state.status == CorridorStatus.onRoute
        ? behindOnRoute
        : math.max(behindAway, slots ~/ 3);
    final first = math.max(0, center - behind);
    final last = math.min(_lastIndex, first + slots - 1);
    final indexes = [for (var i = first; i <= last; i++) i]
      ..sort((a, b) => (a - center).abs().compareTo((b - center).abs()));
    for (final i in indexes) {
      result.add(
        Fence(
          FenceKey.route(i),
          route.pointAt(i * spacing),
          settings.fenceRadiusMeters,
        ),
      );
    }
    return result;
  }

  CorridorEvent _event(
    CorridorEventType type,
    TrackerState state,
    CorridorEventSource source,
    DateTime time, [
    double? offset,
  ]) => CorridorEvent(
    type: type,
    source: source,
    time: time,
    distanceMeters: state.distance,
    routeLengthMeters: route.length,
    offsetMeters: offset,
  );
}
