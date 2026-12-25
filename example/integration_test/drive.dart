// The app that tool/run_e2e.py drives along a route. It reports through the
// system log, because it gets killed on the way.
//
// On its first launch it starts a route of 6 km to the east and passes
// locations for as long as it lives. When launched again it only resumes, so
// everything after the app was killed comes from geofences.
//
// Built with --dart-define=ROUTES=true it follows two routes: that one, and one
// that turns north after 3 km and ends 2.5 km north of it.

import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:geo_corridor/geo_corridor.dart';
import 'package:geolocator/geolocator.dart';
import 'package:path_provider/path_provider.dart';

const several = bool.fromEnvironment('ROUTES');

const straight = [GeoPoint(37.42, -122.08), GeoPoint(37.42, -122.012055)];
const north = [
  GeoPoint(37.42, -122.08),
  GeoPoint(37.42, -122.046028),
  GeoPoint(37.442483, -122.046028),
  GeoPoint(37.442483, -122.012055),
];

void report(String text) {
  // ignore: avoid_print
  print('CORRIDOR_$text');
}

String describe(CorridorEvent e) =>
    '${e.type.name} at=${e.distanceMeters.round()} '
    'off=${e.offsetMeters?.round()} source=${e.source.name} '
    'route=${e.routeIndex} previous=${e.previousRouteIndex} '
    'late=${DateTime.now().difference(e.time).inSeconds}';

@pragma('vm:entry-point')
void callbackDispatcher() {
  GeoCorridor.logger = (line) => report('LOG $line');
  GeoCorridor.handleBackground(
    onEvent: (event) async {
      // Work that takes a moment has to finish too, also after arriving.
      await Future<void>.delayed(const Duration(seconds: 1));
      final now = await GeoCorridor.instance.current();
      report('BACKGROUND ${describe(event)} fences=${now?.activeFences}');
      return true;
    },
  );
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SizedBox());
  GeoCorridor.logger = (line) => report('LOG $line');

  const service = CorridorService(
    callbackDispatcher: callbackDispatcher,
    notificationChannelId: 'drive',
    notificationTitle: 'Driving',
    notificationText: 'Following a route',
  );
  final corridor = GeoCorridor.instance;
  corridor.events.listen((event) => report('STREAM ${describe(event)}'));

  final directory = await getApplicationSupportDirectory();
  final marker = File('${directory.path}/started');
  if (marker.existsSync()) {
    report('RESUMED ${await corridor.resume(service: service)}');
    return;
  }

  try {
    final settings = const CorridorSettings.driving().copyWith(
      // Few fences, so that the window has to move a lot.
      maxActiveFences: several ? 8 : 6,
      // Android can take about 20 seconds to look: 800 m at the speed of the test.
      progressIntervalMeters: 700,
    );
    await corridor.start(
      routes: const [straight, if (several) north],
      settings: settings,
      service: service,
    );
    marker
      ..createSync(recursive: true)
      ..writeAsStringSync('started');
    report('STARTED ${await corridor.current()}');
  } on Exception catch (error) {
    report('FAILED $error');
  }
  // Android gives one every 5 seconds by default: 200 m at the speed of the test.
  final locations = Platform.isAndroid
      ? AndroidSettings(intervalDuration: const Duration(seconds: 1))
      : const LocationSettings();
  Geolocator.getPositionStream(locationSettings: locations).listen(
    (p) => corridor.addLocation(
      LocationFix(
        point: GeoPoint(p.latitude, p.longitude),
        timestamp: p.timestamp,
        accuracyMeters: p.accuracy,
      ),
    ),
    onError: (Object error) => report('NO_LOCATIONS $error'),
  );
}
