/// Tracks whether someone follows a route, also while the app is closed.
library;

export 'package:geofence_foreground_service/constants/location_update_mode.dart';
export 'package:geofence_foreground_service/models/geofence_event.dart';
export 'package:geofence_foreground_service/models/geofencing_status.dart';
export 'package:geofence_foreground_service/models/notification_icon_data.dart';

export 'src/core/engine.dart' show CorridorException, CorridorProgress;
export 'src/core/event.dart';
export 'src/core/geo_point.dart';
export 'src/core/log.dart' show CorridorLogger;
export 'src/core/settings.dart';
export 'src/core/state.dart' show CorridorStatus;
export 'src/geo_corridor.dart';
