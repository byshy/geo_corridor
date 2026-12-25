# Testing

## Moving an emulator or simulator

Start a route, then move the device along it in steps smaller than a geofence, for example 40 m every
second. A jump of several kilometers skips the geofences in between.

**Android emulator.** Use an image with Google Play services and turn on **Google Location Accuracy** in its
location settings. It is off on a new emulator, and `start` throws until it is on. The longitude comes first:

```bash
adb emu geo fix -122.08 37.42
```

With the app closed an emulator hardly looks at its location. Open Google Maps on it to change that.
`balanced` and `off` deliver nothing on an emulator.

**iOS simulator.** The latitude comes first:

```bash
xcrun simctl location booted set 37.42,-122.08
```

## With the app closed

- On an iPhone use a release build (`flutter run --release`): iOS does not start a debug build in the
  background there. On a simulator a debug build works.
- On an iOS simulator end the app with `xcrun simctl terminate booted <bundle id>`. Wait about 40 seconds before
  you move: right after an app was open, iOS treats it better than later.
- On Android swipe the app away. *Force stop* is different: nothing runs until the app is opened again.
- `print` in your handler goes to the log of the device. Better set `GeoCorridor.logger` and write to a file.

## On a real phone

Drive or walk the route. Leave it on purpose once, by at least a few hundred meters, and come back. Test with the
app open and swiped away, at the speed you expect. Have a passenger look at the phone.

## Unit tests

Move the handler out of `callbackDispatcher` into a function of its own, and call it with an event:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:geo_corridor/geo_corridor.dart';

Future<bool> onCorridorEvent(CorridorEvent event) async =>
    event.type != CorridorEventType.offRoute;

void main() {
  test('handles leaving the route', () async {
    final event = CorridorEvent(
      type: CorridorEventType.offRoute,
      source: CorridorEventSource.geofence,
      time: DateTime.utc(2026),
      distanceMeters: 1200,
      routeLengthMeters: 5000,
      offsetMeters: 300,
    );
    expect(await onCorridorEvent(event), isFalse);
  });
}
```
