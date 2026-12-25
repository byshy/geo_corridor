/// How a route is followed. Start from a preset and change what you need with
/// [copyWith].
class CorridorSettings {
  const CorridorSettings({
    required this.toleranceMeters,
    required this.fenceRadiusMeters,
    required this.fenceSpacingMeters,
    required this.arrivalRadiusMeters,
    required this.progressIntervalMeters,
    this.maxActiveFences = 20,
    this.fencesBehind = 2,
    this.offRouteConfirmations = 3,
    this.maxFixAge = const Duration(minutes: 2),
  });

  const CorridorSettings.driving()
    : this(
        toleranceMeters: 50,
        fenceRadiusMeters: 250,
        fenceSpacingMeters: 400,
        arrivalRadiusMeters: 150,
        progressIntervalMeters: 1000,
      );

  const CorridorSettings.cycling()
    : this(
        toleranceMeters: 35,
        fenceRadiusMeters: 150,
        fenceSpacingMeters: 220,
        arrivalRadiusMeters: 100,
        progressIntervalMeters: 500,
      );

  const CorridorSettings.walking()
    : this(
        toleranceMeters: 25,
        fenceRadiusMeters: 120,
        fenceSpacingMeters: 160,
        arrivalRadiusMeters: 100,
        progressIntervalMeters: 200,
      );

  /// How far from the line still counts as on the route, when there is a
  /// location to measure with. The accuracy of a fix is given the benefit of
  /// the doubt.
  final double toleranceMeters;

  /// The radius of each geofence along the route. Phones detect fences smaller
  /// than about 100 to 150 m unreliably.
  final double fenceRadiusMeters;

  /// The distance between fence centers, along the route. Must be less than
  /// twice [fenceRadiusMeters], so neighbours overlap.
  final double fenceSpacingMeters;

  /// How close to the end counts as arrived. Also the radius of the last
  /// geofence, so the limits of [fenceRadiusMeters] apply.
  final double arrivalRadiusMeters;

  /// How far the device moves along the route between two progress events.
  final double progressIntervalMeters;

  /// How many geofences are registered at once. iOS allows 20 for the whole
  /// app and Android 100: lower this by the number the app uses itself.
  final int maxActiveFences;

  /// How many of them stay behind the device, for when it turns around.
  final int fencesBehind;

  /// How many fixes given by the app in a row must be off the route before it
  /// is reported. Does not apply to leaving the last geofence, and with
  /// geofences two are enough when the device is far off the route.
  final int offRouteConfirmations;

  /// Fixes older than this, or this far in the future, are ignored.
  final Duration maxFixAge;

  CorridorSettings copyWith({
    double? toleranceMeters,
    double? fenceRadiusMeters,
    double? fenceSpacingMeters,
    double? arrivalRadiusMeters,
    double? progressIntervalMeters,
    int? maxActiveFences,
    int? fencesBehind,
    int? offRouteConfirmations,
    Duration? maxFixAge,
  }) => CorridorSettings(
    toleranceMeters: toleranceMeters ?? this.toleranceMeters,
    fenceRadiusMeters: fenceRadiusMeters ?? this.fenceRadiusMeters,
    fenceSpacingMeters: fenceSpacingMeters ?? this.fenceSpacingMeters,
    arrivalRadiusMeters: arrivalRadiusMeters ?? this.arrivalRadiusMeters,
    progressIntervalMeters:
        progressIntervalMeters ?? this.progressIntervalMeters,
    maxActiveFences: maxActiveFences ?? this.maxActiveFences,
    fencesBehind: fencesBehind ?? this.fencesBehind,
    offRouteConfirmations: offRouteConfirmations ?? this.offRouteConfirmations,
    maxFixAge: maxFixAge ?? this.maxFixAge,
  );

  /// Throws an [ArgumentError] for values that cannot work together.
  void validate() {
    void check(bool ok, String message) {
      if (!ok) throw ArgumentError('CorridorSettings: $message');
    }

    for (final (name, value) in [
      ('toleranceMeters', toleranceMeters),
      ('fenceRadiusMeters', fenceRadiusMeters),
      ('fenceSpacingMeters', fenceSpacingMeters),
      ('arrivalRadiusMeters', arrivalRadiusMeters),
      ('progressIntervalMeters', progressIntervalMeters),
    ]) {
      check(value.isFinite && value > 0, '$name must be greater than 0');
    }
    check(
      fenceSpacingMeters < 2 * fenceRadiusMeters,
      'fenceSpacingMeters must be less than twice fenceRadiusMeters, '
      'or there are gaps between the fences',
    );
    check(
      toleranceMeters <= fenceRadiusMeters,
      'toleranceMeters must not be more than fenceRadiusMeters',
    );
    check(fencesBehind >= 0, 'fencesBehind must not be negative');
    check(
      maxActiveFences >= fencesBehind + 3 && maxActiveFences <= 100,
      'maxActiveFences must be between fencesBehind + 3 and 100',
    );
    check(
      offRouteConfirmations >= 1,
      'offRouteConfirmations must be at least 1',
    );
    check(maxFixAge > Duration.zero, 'maxFixAge must be positive');
  }

  Map<String, Object?> toJson() => {
    'tolerance': toleranceMeters,
    'radius': fenceRadiusMeters,
    'spacing': fenceSpacingMeters,
    'arrival': arrivalRadiusMeters,
    'progress': progressIntervalMeters,
    'maxFences': maxActiveFences,
    'behind': fencesBehind,
    'confirmations': offRouteConfirmations,
    'maxFixAgeMs': maxFixAge.inMilliseconds,
  };

  factory CorridorSettings.fromJson(Map<String, Object?> json) {
    double number(String key) => (json[key]! as num).toDouble();
    return CorridorSettings(
      toleranceMeters: number('tolerance'),
      fenceRadiusMeters: number('radius'),
      fenceSpacingMeters: number('spacing'),
      arrivalRadiusMeters: number('arrival'),
      progressIntervalMeters: number('progress'),
      maxActiveFences: json['maxFences']! as int,
      fencesBehind: json['behind']! as int,
      offRouteConfirmations: json['confirmations']! as int,
      maxFixAge: Duration(milliseconds: json['maxFixAgeMs']! as int),
    );
  }
}
