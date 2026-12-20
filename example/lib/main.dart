import 'dart:async';

import 'package:flutter/material.dart';
import 'package:geo_corridor/geo_corridor.dart';
import 'package:geolocator/geolocator.dart';

/// Runs for every geofence event, also when the app is closed. Show a
/// notification or call your server here.
@pragma('vm:entry-point')
void callbackDispatcher() {
  GeoCorridor.handleBackground(
    onEvent: (event) async {
      debugPrint('In the background: $event');
      return true;
    },
  );
}

const service = CorridorService(
  callbackDispatcher: callbackDispatcher,
  notificationChannelId: 'route',
  notificationTitle: 'Following your route',
  notificationText: 'You will hear when you leave it',
);

void main() {
  runApp(const MaterialApp(home: RoutePage()));
}

class RoutePage extends StatefulWidget {
  const RoutePage({super.key});

  @override
  State<RoutePage> createState() => _RoutePageState();
}

class _RoutePageState extends State<RoutePage> {
  final _corridor = GeoCorridor.instance;
  final _log = <CorridorEvent>[];
  StreamSubscription<CorridorEvent>? _events;
  StreamSubscription<Position>? _positions;
  CorridorProgress? _progress;
  String? _error;

  @override
  void initState() {
    super.initState();
    _events = _corridor.events.listen((event) {
      setState(() => _log.insert(0, event));
      _refresh();
    });
    _resume();
  }

  @override
  void dispose() {
    _events?.cancel();
    _positions?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    final progress = await _corridor.current();
    if (mounted) setState(() => _progress = progress);
  }

  Future<void> _resume() async {
    try {
      final progress = await _corridor.resume(service: service);
      if (progress != null && progress.status != CorridorStatus.arrived) {
        _passLocations();
      }
    } on CorridorException catch (error) {
      if (mounted) setState(() => _error = error.message);
    }
    await _refresh();
  }

  /// Optional: more precise while the app is open.
  void _passLocations() {
    _positions ??= Geolocator.getPositionStream().listen(
      (position) => _corridor.addLocation(_fix(position)),
      onError: (Object error) => debugPrint('No locations: $error'),
    );
  }

  LocationFix _fix(Position position) => LocationFix(
    point: GeoPoint(position.latitude, position.longitude),
    timestamp: position.timestamp,
    accuracyMeters: position.accuracy,
  );

  Future<bool> _askPermission() async {
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.whileInUse) {
      // "Always" can only be asked for after "while in use".
      permission = await Geolocator.requestPermission();
    }
    return permission == LocationPermission.always;
  }

  /// A route of 5 km north, from where the device is.
  Future<void> _start() async {
    setState(() => _error = null);
    try {
      if (!await _askPermission()) {
        setState(() => _error = 'Allow location "always" in the settings.');
        return;
      }
      final here = _fix(await Geolocator.getCurrentPosition());
      await _corridor.start(
        routes: [
          [
            here.point,
            GeoPoint(here.point.latitude + 0.045, here.point.longitude),
          ],
        ],
        settings: const CorridorSettings.walking(),
        service: service,
        currentLocation: here,
      );
      _passLocations();
    } on Exception catch (error) {
      if (mounted) setState(() => _error = '$error');
    }
    await _refresh();
  }

  Future<void> _stop() async {
    await _positions?.cancel();
    _positions = null;
    await _corridor.stop();
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final progress = _progress;
    return Scaffold(
      appBar: AppBar(title: const Text('geo_corridor')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              progress?.status.name ?? 'no route',
              style: Theme.of(context).textTheme.headlineMedium,
            ),
            const SizedBox(height: 8),
            LinearProgressIndicator(value: progress?.fraction ?? 0),
            const SizedBox(height: 8),
            if (progress != null)
              Text(
                '${progress.distanceMeters.round()} of '
                '${progress.routeLengthMeters.round()} m, '
                '${progress.activeFences} geofences, notices leaving after '
                'about ${progress.detectionMeters.round()} m',
              ),
            if (_error != null)
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: progress == null ? _start : _stop,
              child: Text(progress == null ? 'Follow 5 km north' : 'Stop'),
            ),
            const Divider(height: 32),
            Expanded(
              child: ListView(
                children: [
                  for (final event in _log)
                    ListTile(
                      dense: true,
                      title: Text(event.type.name),
                      subtitle: Text(
                        '${event.distanceMeters.round()} m, from a '
                        '${event.source.name}',
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
