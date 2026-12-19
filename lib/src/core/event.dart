enum CorridorEventType {
  /// The device moved along the route. The first one means it joined the route.
  progress,

  /// The device left the route.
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

  /// How far from the line the device is. Null without a usable location.
  final double? offsetMeters;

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
  );

  @override
  String toString() =>
      'CorridorEvent(${type.name}, ${distanceMeters.round()} of '
      '${routeLengthMeters.round()} m, ${source.name})';
}
