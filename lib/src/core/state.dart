import 'geo_point.dart';

enum CorridorStatus {
  /// The device has not been on the route yet.
  approaching,
  onRoute,
  offRoute,
  arrived,
}

/// Everything the tracker remembers between two events. Saved after each one,
/// because the app can be gone before the next.
class TrackerState {
  const TrackerState({
    this.status = CorridorStatus.approaching,
    this.distance = 0,
    this.windowCenter = 0,
    this.inside = const {},
    this.offVotes = 0,
    this.lastFixMs,
    this.lastProgress = 0,
    this.anchor,
    this.anchorRadius = 0,
    this.anchorGeneration = 0,
  });

  final CorridorStatus status;

  /// Meters along the route where the device is, or was last on it.
  final double distance;

  /// Meters along the route the fences are placed around. Differs from
  /// [distance] while the device is away from the route.
  final double windowCenter;

  /// Keys of the route fences the device is in.
  final Set<String> inside;

  /// Fixes in a row that were off the route.
  final int offVotes;
  final int? lastFixMs;

  /// [distance] at the last progress event.
  final double lastProgress;

  /// Center of the fence around a device that is away from the route. Leaving
  /// it is the cue to look where the device went.
  final GeoPoint? anchor;
  final double anchorRadius;
  final int anchorGeneration;

  TrackerState copyWith({
    CorridorStatus? status,
    double? distance,
    double? windowCenter,
    Set<String>? inside,
    int? offVotes,
    int? lastFixMs,
    double? lastProgress,
  }) => TrackerState(
    status: status ?? this.status,
    distance: distance ?? this.distance,
    windowCenter: windowCenter ?? this.windowCenter,
    inside: inside ?? this.inside,
    offVotes: offVotes ?? this.offVotes,
    lastFixMs: lastFixMs ?? this.lastFixMs,
    lastProgress: lastProgress ?? this.lastProgress,
    anchor: anchor,
    anchorRadius: anchorRadius,
    anchorGeneration: anchorGeneration,
  );

  TrackerState withAnchor(GeoPoint? center, double radius) => TrackerState(
    status: status,
    distance: distance,
    windowCenter: windowCenter,
    inside: inside,
    offVotes: offVotes,
    lastFixMs: lastFixMs,
    lastProgress: lastProgress,
    anchor: center,
    anchorRadius: radius,
    anchorGeneration: center == null ? anchorGeneration : anchorGeneration + 1,
  );

  Map<String, Object?> toJson() => {
    'status': status.name,
    'distance': distance,
    'center': windowCenter,
    'inside': inside.toList(),
    'offVotes': offVotes,
    'lastFixMs': lastFixMs,
    'lastProgress': lastProgress,
    'anchor': anchor == null ? null : [anchor!.latitude, anchor!.longitude],
    'anchorRadius': anchorRadius,
    'anchorGeneration': anchorGeneration,
  };

  factory TrackerState.fromJson(Map<String, Object?> json) {
    final anchor = (json['anchor'] as List?)?.cast<num>();
    return TrackerState(
      status: CorridorStatus.values.byName(json['status']! as String),
      distance: (json['distance']! as num).toDouble(),
      windowCenter: (json['center']! as num).toDouble(),
      inside: (json['inside']! as List).cast<String>().toSet(),
      offVotes: json['offVotes']! as int,
      lastFixMs: json['lastFixMs'] as int?,
      lastProgress: (json['lastProgress']! as num).toDouble(),
      anchor: anchor == null
          ? null
          : GeoPoint(anchor[0].toDouble(), anchor[1].toDouble()),
      anchorRadius: (json['anchorRadius']! as num).toDouble(),
      anchorGeneration: json['anchorGeneration']! as int,
    );
  }
}
