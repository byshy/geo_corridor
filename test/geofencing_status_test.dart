import 'package:flutter_test/flutter_test.dart';
import 'package:geo_corridor/geo_corridor.dart';
import 'package:geofence_foreground_service/geofence_foreground_service_platform_interface.dart';

const _allowed = GeofencingStatus(
  permission: GeofencingPermission.always,
  isPreciseLocationAllowed: true,
  isLocationTurnedOn: true,
  isServiceRunning: true,
);
const _whileInUse = GeofencingStatus(
  permission: GeofencingPermission.whileInUse,
  isPreciseLocationAllowed: true,
  isLocationTurnedOn: true,
  isServiceRunning: false,
);

class _Platform extends GeofenceForegroundServicePlatform {
  @override
  Future<GeofencingStatus> getGeofencingStatus() async => _whileInUse;

  @override
  Stream<GeofencingStatus> get onStatusChanged =>
      Stream.fromIterable([_whileInUse, _allowed]);
}

void main() {
  setUp(() => GeofenceForegroundServicePlatform.instance = _Platform());

  test('says what keeps geofences from being reported', () async {
    final status = await GeoCorridor.instance.getGeofencingStatus();
    expect(status.canMonitorZones, isFalse);
    expect(status.problems, {GeofencingProblem.backgroundPermissionMissing});
  });

  test('tells the app when that changes', () async {
    expect(await GeoCorridor.instance.onGeofencingStatusChanged.toList(), [
      _whileInUse,
      _allowed,
    ]);
  });
}
