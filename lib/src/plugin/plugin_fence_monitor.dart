import 'dart:io';
import 'dart:ui';

import 'package:geofence_foreground_service/constants/geofence_event_type.dart';
import 'package:geofence_foreground_service/constants/location_update_mode.dart';
import 'package:geofence_foreground_service/exports.dart';
import 'package:geofence_foreground_service/geofence_foreground_service.dart';
import 'package:geofence_foreground_service/models/geofence_event.dart';
import 'package:geofence_foreground_service/models/zone.dart';

import '../core/fence.dart';
import '../core/geo_point.dart';
import '../core/log.dart';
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

  /// iOS can start the closed app for a geofence without a scene. Then `main`
  /// does not run, so the app does not call `resume`, and iOS suspends it about
  /// 10 seconds later. With the service started it keeps running. Android keeps
  /// or restores the service itself.
  @override
  Future<void> ensureService(SavedService service) async {
    if (!Platform.isIOS || await _plugin.isForegroundServiceRunning()) return;
    final callback = PluginUtilities.getCallbackFromHandle(
      CallbackHandle.fromRawHandle(service.callbackHandle),
    );
    // Null when an update of the app renamed or moved it, until it is opened.
    final started =
        callback is void Function() &&
        await _plugin.startGeofencingService(
          // iOS shows no notification, but the plugin refuses empty texts.
          notificationChannelId: 'geo_corridor',
          contentTitle: 'geo_corridor',
          contentText: 'geo_corridor',
          callbackDispatcher: callback,
          locationUpdateMode: LocationUpdateMode.fromWireName(
            service.updateMode,
          ),
        );
    corridorLog(
      () => 'service: ${started ? 'started again' : 'could not start again'}',
    );
  }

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
