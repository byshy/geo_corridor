import 'package:geofence_foreground_service/constants/geofence_event_type.dart';
import 'package:geofence_foreground_service/exports.dart';
import 'package:geofence_foreground_service/geofence_foreground_service.dart';
import 'package:geofence_foreground_service/models/geofence_event.dart';
import 'package:geofence_foreground_service/models/zone.dart';

import '../core/fence.dart';
import '../core/geo_point.dart';
import '../core/ports.dart';

/// Monitors fences with the `geofence_foreground_service` plugin.
class PluginFenceMonitor implements FenceMonitor {
  final _plugin = GeofenceForegroundService();

  Zone _zone(
    Fence fence,
    String id, {
    required bool probe,
    required bool again,
  }) => Zone(
    id: id,
    radius: fence.radiusMeters,
    coordinates: [LatLng.degree(fence.center.latitude, fence.center.longitude)],
    triggers: const [GeofenceEventType.enter, GeofenceEventType.exit],
    initialTriggers: [
      GeofenceEventType.enter,
      if (probe) GeofenceEventType.exit,
    ],
    repeatInitialTrigger: again,
    notificationResponsivenessMs: 0,
  );

  @override
  Future<Set<String>> add(
    List<Fence> fences,
    String Function(String key) idOf, {
    Set<String> probes = const {},
    Set<String> again = const {},
  }) async {
    final zones = [
      for (final f in fences)
        _zone(
          f,
          idOf(f.key),
          probe: probes.contains(f.key),
          again: again.contains(f.key),
        ),
    ];
    if (await _plugin.addGeofenceZones(zones: zones)) {
      return {for (final f in fences) f.key};
    }
    // All or nothing failed. Take what there is room for.
    final added = <String>{};
    for (final (i, fence) in fences.indexed) {
      if (!await _plugin.addGeofenceZone(zone: zones[i])) break;
      added.add(fence.key);
    }
    return added;
  }

  @override
  Future<bool> remove(String id) => _plugin.removeGeofenceZone(zoneId: id);

  @override
  Future<void> stopService() => _plugin.stopGeofencingService();
}

LocationFix? fixOf(GeofenceLocation? location) => location == null
    ? null
    : LocationFix(
        point: GeoPoint(
          location.coordinate.latitude.degrees,
          location.coordinate.longitude.degrees,
        ),
        timestamp: location.timestamp,
        accuracyMeters: location.accuracyMeters,
      );
