---
name: geo-corridor-integration
description: >-
  Integrates the geo_corridor Flutter package: tells whether a device follows a planned route, with
  progress, off-route, back-on-route and arrival events on Android and iOS, also while the app is closed.
  Use when adding route monitoring, off-route alerts or arrival detection to a Flutter app with this
  package, when changing its settings or background handler, or when its events do not arrive.
---

# Integrating geo_corridor

Do the steps in order. Step 2 is the one most often left incomplete, and then iOS events are lost without an
error.

The full documentation ships inside the package: `README.md` and `doc/*.md`. Find the package's folder through
`rootUri` in `.dart_tool/package_config.json`, or read it at https://github.com/byshy/geo_corridor. Where this
file and the README of the installed version disagree, follow the README.

## 1. Check that it fits

- Needs Flutter 3.44, Android 8.0 (`minSdk` 26) and iOS 13, or the Flutter version's own
  minimum if that is higher.
- The app must already have the route as a list of coordinates. The package does not fetch routes, draw maps or
  give directions.
- With the app closed, leaving the route is noticed after hundreds of meters and up to a few minutes.
- One trip at a time. It can have several alternative routes.

Add `geo_corridor`, and `permission_handler` unless the app already has a way to ask for permissions.

## 2. Set up the platforms

**Android**: set `minSdk` to 26 or higher in `android/app/build.gradle.kts`. Do not add permissions, a service or
a receiver to `AndroidManifest.xml`.

**iOS**, all three. Leave the deployment target as it is:

1. In `ios/Runner/Info.plist`: `NSLocationWhenInUseUsageDescription` and
   `NSLocationAlwaysAndWhenInUseUsageDescription`, with a text that explains this app's reason.
2. In `ios/Runner/Info.plist`: `UIBackgroundModes` with `location` and `fetch`. Without `location` the app crashes
   when a route starts.
3. In `ios/Runner/AppDelegate.swift`, inside `application(_:didFinishLaunchingWithOptions:)` and before its
   `return`:

   ```swift
   // also: import geofence_foreground_service
   GeofenceForegroundServicePlugin.setPluginRegistrantCallback { registry in
     GeneratedPluginRegistrant.register(with: registry)
   }
   ```

   Not in `didInitializeImplicitFlutterEngine`: iOS can start the app for a geofence without calling it.

With `permission_handler` and CocoaPods, also add `PERMISSION_LOCATION=1` and `PERMISSION_NOTIFICATIONS=1` to
`GCC_PREPROCESSOR_DEFINITIONS` in the Podfile's `post_install`, as its README explains. Without them every request is denied without a dialog.

## 3. Write the handler and the service

```dart
import 'package:geo_corridor/geo_corridor.dart'; // the whole public API

@pragma('vm:entry-point')
void callbackDispatcher() {
  GeoCorridor.handleBackground(
    onEvent: (event) async {
      switch (event.type) {
        case CorridorEventType.progress:
        case CorridorEventType.offRoute:
        case CorridorEventType.backOnRoute:
        case CorridorEventType.arrived:
        // Show a notification, call the server...
      }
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
```

- `callbackDispatcher` must be a **top-level or static** function with the pragma, and must not set another
  geofence handler.
- It runs in **another isolate**. It cannot read the app's variables, providers or singletons. Initialize there
  whatever the handler needs, and pass data through storage.
- Return `true` when done. On `false` or an error the event is passed again with the next one, 3 times in all.
  After `arrived` that is at once, so save what must reach a server.
- Keep it under about 30 seconds.

## 4. Ask for permissions, start, resume, stop

```dart
import 'package:geo_corridor/geo_corridor.dart';
import 'package:permission_handler/permission_handler.dart';

Future<bool> followRoute(List<GeoPoint> points) async {
  if (!await Permission.location.request().isGranted) return false;
  if (!await Permission.locationAlways.request().isGranted) return false;
  await Permission.notification.request();
  try {
    await GeoCorridor.instance.start(
      routes: [points],
      settings: const CorridorSettings.driving(), // or cycling(), walking()
      service: service,
    );
    return true;
  } on CorridorException {
    return false; // The OS did not cooperate: tell the user.
  }
}
```

- Ask in this order: location, then location "always", then notifications. **Check "always"**: on iOS `start` does
  not throw without it. On Android the location must be the precise one.
- `GeoPoint` is latitude, longitude. Many routing services, and GeoJSON, give longitude first.
- Points in travel order, with the full geometry of the road. A simplified line causes false `offRoute` events.
- An `ArgumentError` from `start` means a bad route or setting: fix the code or the data, do not hide it.
- Call `GeoCorridor.instance.resume(service: service)` in `main()` on **every app start**, after
  `WidgetsFlutterBinding.ensureInitialized()` and `runApp`. Catch `CorridorException`.
- `resume` and `current` return null without a trip. After arriving they return the last state, with
  `status == CorridorStatus.arrived`, until `stop()`: do not show that as an active trip.
- `start` **replaces** the active trip. Do not call it again for one that is still active.
- Pass `currentLocation` to `start` when the device may not be at the start of the route.
- Listen to `GeoCorridor.instance.onGeofencingStatusChanged` while there is a trip. Tell the user when
  `status.canMonitorZones` is false, and call `resume(service: service)` once it is true again.
- Call `stop()` when the user cancels. Arriving ends the trip by itself.
- Does the app already use `geofence_foreground_service`? An app has one geofence handler. Move the existing one to
  `onOtherGeofence`, make its dispatcher call `GeoCorridor.handleBackground`, and leave out `service` if the app
  starts the plugin's service itself.

## 5. Show and refine while the app runs

- `GeoCorridor.instance.events` is a stream of events, only while the app runs. A geofence event with the app open
  arrives there **and** in the handler. To notify once, handle only
  `event.source == CorridorEventSource.location` in the stream.
- `current()` gives the progress for the UI, also after the app was closed.
- Pass locations with `addLocation` for more precision: about `toleranceMeters` plus the distance covered
  in 3 locations. Any location plugin will do.
- Several possible routes: pass them all in `routes`, the most likely one first, each up to the destination.
- iOS allows 20 geofences per app. If the app adds its own, lower `maxActiveFences` and handle them in
  `onOtherGeofence`.
- Keep `locationUpdateMode` at `highAccuracy` unless battery matters more than timely events.

## 6. Verify

1. Run `flutter analyze` and build for both platforms.
2. Check the iOS files again against step 2. Nothing warns about a missing one.
3. On an Android emulator turn on Google Location Accuracy. It is off by default, and `start` throws until it is on.
4. Move the device along the route: `adb emu geo fix <lng> <lat>` or
   `xcrun simctl location booted set <lat>,<lng>`. Mind the different order.
5. Test with the app closed too: `doc/testing.md` says how.

If something fails, set `GeoCorridor.logger` in `main` and in `callbackDispatcher`, and look the symptom up in
`doc/troubleshooting.md`.
