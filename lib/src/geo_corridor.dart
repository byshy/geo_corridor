import 'dart:async';
import 'dart:isolate';
import 'dart:ui';

import 'package:geofence_foreground_service/constants/geofence_event_type.dart';
import 'package:geofence_foreground_service/constants/location_update_mode.dart';
import 'package:geofence_foreground_service/geofence_foreground_service.dart';
import 'package:geofence_foreground_service/models/geofence_event.dart';
import 'package:geofence_foreground_service/models/geofencing_status.dart';
import 'package:geofence_foreground_service/models/notification_icon_data.dart';

import 'core/engine.dart';
import 'core/event.dart';
import 'core/geo_point.dart';
import 'core/log.dart';
import 'core/route_group.dart';
import 'core/route_line.dart';
import 'core/settings.dart';
import 'core/state.dart';
import 'io/file_store.dart';
import 'plugin/plugin_fence_monitor.dart';

/// How `geofence_foreground_service` runs while a route is followed.
class CorridorService {
  const CorridorService({
    required this.callbackDispatcher,
    required this.notificationChannelId,
    required this.notificationTitle,
    required this.notificationText,
    this.notificationIcon,
    this.serviceId,
    this.locationUpdateMode = LocationUpdateMode.highAccuracy,
    this.androidLocationInterval,
  });

  /// A top level function marked `@pragma('vm:entry-point')` that calls
  /// [GeoCorridor.handleBackground].
  final void Function() callbackDispatcher;

  /// The notification Android shows while the route is followed.
  final String notificationChannelId;
  final String notificationTitle;
  final String notificationText;
  final NotificationIconData? notificationIcon;
  final int? serviceId;

  /// How often the service asks for a location. Less saves battery, and makes
  /// the OS notice geofences later.
  final LocationUpdateMode locationUpdateMode;

  /// How often the service asks for a location on Android, with
  /// [LocationUpdateMode.highAccuracy] only. 5 seconds when left out, and at
  /// least 1 second.
  ///
  /// A longer interval saves battery, but Android then notices geofences later
  /// and misses those the device crosses between two locations.
  final Duration? androidLocationInterval;
}

/// Tracks whether the device follows a route, or one of several.
class GeoCorridor {
  GeoCorridor._();

  static final GeoCorridor instance = GeoCorridor._();

  static const _portName = 'geo_corridor.events';

  final _engine = CorridorEngine(FileCorridorStore(), PluginFenceMonitor());
  ReceivePort? _port;

  /// Gets a line for every location and geofence event, what was decided, and
  /// which geofences changed. For finding out why something was (not) noticed.
  ///
  /// Holds for the isolate it is set in: set it in `main` and in the
  /// `callbackDispatcher` function. The lines contain locations.
  static set logger(CorridorLogger? logger) => corridorLogger = logger;

  late final _events = StreamController<CorridorEvent>.broadcast(
    onListen: _listenToBackground,
    onCancel: _stopListening,
  );

  /// Everything noticed while the app runs, whether by a geofence or by a
  /// location passed to [addLocation]. What happened while the app was closed
  /// only went to the handler of [handleBackground]; see [current].
  Stream<CorridorEvent> get events => _events.stream;

  void _listenToBackground() {
    final port = ReceivePort();
    _port = port;
    // After a hot restart the name still belongs to the old isolate.
    IsolateNameServer.removePortNameMapping(_portName);
    IsolateNameServer.registerPortWithName(port.sendPort, _portName);
    port.listen(
      (message) => _events.add(
        CorridorEvent.fromJson((message as Map).cast<String, Object?>()),
      ),
    );
  }

  void _stopListening() {
    IsolateNameServer.removePortNameMapping(_portName);
    _port?.close();
    _port = null;
  }

  /// Starts following [routes]: one, or several of which the device may take
  /// any. Each is the points of a line in travel order. Replaces what was
  /// followed before.
  ///
  /// Several routes are one trip: the device is off the route when it has left
  /// all of them, and it arrives at the end of the one it is on.
  /// [CorridorEvent.routeIndex] tells which one that is, and
  /// [CorridorEvent.previousRouteIndex] that it changed. Where routes share a
  /// road the device stays on the one it was on, or else is on the first one in
  /// [routes].
  ///
  /// The app must have permission to use the location "always" (and to show
  /// notifications on Android 13 and up).
  ///
  /// Pass [service] to let the package start and stop the background service.
  /// Leave it out when the app uses `geofence_foreground_service` itself and
  /// has started it already.
  ///
  /// With [currentLocation] the first geofences are placed where the device
  /// is, which matters when it does not begin at the start of a route.
  ///
  /// Throws an [ArgumentError] for routes or settings that cannot work, also
  /// when [CorridorSettings.maxActiveFences] is too low for the number of
  /// routes (the default of 20 is enough for six), and a [CorridorException]
  /// when the OS does not cooperate.
  Future<void> start({
    required List<List<GeoPoint>> routes,
    CorridorSettings settings = const CorridorSettings.driving(),
    CorridorService? service,
    LocationFix? currentLocation,
  }) async {
    settings.validate();
    // Throws before anything has changed.
    RouteGroup([for (final route in routes) RouteLine(route)], settings);
    if (service != null) await _startService(service);
    final List<CorridorEvent> events;
    try {
      events = await _engine.start(
        routes: routes,
        settings: settings,
        ownsService: service != null,
        fix: currentLocation,
      );
    } catch (_) {
      if (service != null) {
        await GeofenceForegroundService().stopGeofencingService();
      }
      rethrow;
    }
    events.forEach(_events.add);
  }

  Future<void> _startService(CorridorService service) async {
    final interval = service.androidLocationInterval;
    if (interval != null && interval < const Duration(seconds: 1)) {
      throw ArgumentError.value(
        interval,
        'androidLocationInterval',
        'must be at least 1 second',
      );
    }
    final started = await GeofenceForegroundService().startGeofencingService(
      notificationChannelId: service.notificationChannelId,
      contentTitle: service.notificationTitle,
      contentText: service.notificationText,
      serviceId: service.serviceId,
      callbackDispatcher: service.callbackDispatcher,
      notificationIconData: service.notificationIcon,
      locationUpdateMode: service.locationUpdateMode,
      androidLocationInterval: interval,
    );
    if (!started) {
      throw const CorridorException('The geofence service did not start.');
    }
  }

  /// Call this when the app starts. Continues the route that was followed, if
  /// any, and repairs what the system may have dropped: after Force stop on
  /// Android nothing runs until the app is opened.
  ///
  /// Pass the same [service] as to [start]. Returns null when no route is
  /// active.
  Future<CorridorProgress?> resume({CorridorService? service}) async {
    final before = await _engine.current();
    if (before == null) return null;
    if (service != null && before.status != CorridorStatus.arrived) {
      await _startService(service);
    }
    return _engine.resume();
  }

  /// Where the device is on the route, or null when no route is active. After
  /// arriving the route stays available until [stop] or the next [start].
  Future<CorridorProgress?> current() => _engine.current();

  /// Whether the OS can report geofences right now, and what is in the way if
  /// not: a missing permission, or location being turned off.
  ///
  /// Google Location Accuracy on Android is not covered. Throws a
  /// `PlatformException` when it cannot be read.
  Future<GeofencingStatus> getGeofencingStatus() =>
      GeofenceForegroundService().getGeofencingStatus();

  /// The current [GeofencingStatus], followed by a new one whenever it changes
  /// while the app runs.
  ///
  /// Once a problem is solved, call [resume] with the same service as to
  /// [start]: on Android the service has stopped when the user took the
  /// permission away.
  Stream<GeofencingStatus> get onGeofencingStatusChanged =>
      GeofenceForegroundService().onStatusChanged;

  /// Passes a location from whatever source the app has. Optional: it makes
  /// tracking more precise while the app runs. Without an active route nothing
  /// happens.
  Future<void> addLocation(LocationFix location) async {
    final events = await _engine.addLocation(location);
    events.forEach(_events.add);
  }

  /// Stops following the route and forgets it.
  Future<void> stop() => _engine.stop();

  /// Handles what the OS reports, also when it started the app for it. Call it
  /// from the `callbackDispatcher` function, and nothing else there that sets
  /// a geofence handler.
  ///
  /// [onEvent] gets every event that came from a geofence, with the app open
  /// or closed. Return true when it was dealt with; otherwise it is passed
  /// again together with the next event, three times at most. Keep it short:
  /// iOS gives about 30 seconds.
  ///
  /// [onOtherGeofence] gets the events of geofences the app added itself.
  static void handleBackground({
    required Future<bool> Function(CorridorEvent event) onEvent,
    Future<bool> Function(GeofenceEvent event)? onOtherGeofence,
  }) {
    final engine = CorridorEngine(FileCorridorStore(), PluginFenceMonitor());
    GeofenceForegroundService().handleEvents(
      onEvent: (event) async {
        if (!CorridorEngine.ownsFence(event.zoneId)) {
          return await onOtherGeofence?.call(event) ?? true;
        }
        if (event.type.isEnter || event.type.isExit) {
          final events = await engine.onFence(
            event.zoneId,
            entered: event.type.isEnter,
            fix: fixOf(event.location),
          );
          final app = IsolateNameServer.lookupPortByName(_portName);
          for (final event in events) {
            app?.send(event.toJson());
          }
        }
        await engine.deliverPending(onEvent);
        // Never ask the OS to try again: that would hold up the geofence
        // events after this one, and with them the tracking.
        return true;
      },
    );
  }
}
