enum CorridorEventType {
  /// The device moved along the route. The first one means it joined the route.
  /// Of several routes, also sent when it changes to another one: see
  /// [CorridorEvent.previousRouteIndex].
  progress,

  /// The device left the route. Of several routes: it left all of them.
  offRoute,

  /// The device is on the route again.
  backOnRoute,

  /// The device reached the end. Tracking has stopped.
  arrived,
}

/// What made the package notice something.
enum CorridorEventSource {
  /// A geofence of the OS. Works while the app is closed, with a precision of
  /// a few hundred meters.
  geofence,

  /// A fix the app passed to `addLocation`.
  location,
}

class CorridorEvent {
  const CorridorEvent({
    required this.type,
    required this.source,
    required this.time,
    required this.distanceMeters,
    required this.routeLengthMeters,
    this.offsetMeters,
    this.routeIndex = 0,
    this.previousRouteIndex,
  });

  final CorridorEventType type;
  final CorridorEventSource source;

  /// When the device was there if that is known, otherwise when it was
  /// noticed. UTC.
  final DateTime time;

  /// How far along the route the device is. While off the route: where it was
  /// last on it.
  final double distanceMeters;

  final double routeLengthMeters;

  /// How far from the line the device is, with several routes from the nearest
  /// one. Null without a usable location.
  final double? offsetMeters;

  /// The route the device is on, or was last on: its place in the list given to
  /// `start`. The distances are along this one.
  final int routeIndex;

  /// The route the device was on before, when this event says that it changed
  /// to another one. Otherwise null.
  final int? previousRouteIndex;

  double get remainingMeters => routeLengthMeters - distanceMeters;

  /// From 0 to 1.
  double get fraction => distanceMeters / routeLengthMeters;

  Map<String, Object?> toJson() => {
    'type': type.name,
    'source': source.name,
    'time': time.millisecondsSinceEpoch,
    'distance': distanceMeters,
    'length': routeLengthMeters,
    'offset': offsetMeters,
    'route': routeIndex,
    if (previousRouteIndex != null) 'previous': previousRouteIndex,
  };

  factory CorridorEvent.fromJson(Map<String, Object?> json) => CorridorEvent(
    type: CorridorEventType.values.byName(json['type']! as String),
    source: CorridorEventSource.values.byName(json['source']! as String),
    time: DateTime.fromMillisecondsSinceEpoch(
      json['time']! as int,
      isUtc: true,
    ),
    distanceMeters: (json['distance']! as num).toDouble(),
    routeLengthMeters: (json['length']! as num).toDouble(),
    offsetMeters: (json['offset'] as num?)?.toDouble(),
    // Version 0.1.0 did not save it.
    routeIndex: json['route'] as int? ?? 0,
    previousRouteIndex: json['previous'] as int?,
  );

  @override
  String toString() =>
      'CorridorEvent(${type.name}, ${distanceMeters.round()} of '
      '${routeLengthMeters.round()} m, ${source.name}'
      ', route $routeIndex'
      '${previousRouteIndex == null ? '' : ' after $previousRouteIndex'})';
}
