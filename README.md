<p align="center">
  <img src="https://raw.githubusercontent.com/byshy/geo_corridor/main/assets/images/banner.svg" alt="geo_corridor: route tracking for Flutter. Know when someone leaves a planned route, comes back or arrives, even if the app is closed." width="100%">
</p>

[![pub package](https://img.shields.io/pub/v/geo_corridor.svg)](https://pub.dev/packages/geo_corridor)
[![Flutter 3.44 or newer](https://img.shields.io/badge/flutter-%3E%3D3.44.0-blue.svg)](#requirements)
[![Platforms: Android and iOS](https://img.shields.io/badge/platform-android%20%7C%20ios-lightgrey.svg)](#requirements)
[![License: Apache 2.0](https://img.shields.io/badge/license-Apache%202.0-blue.svg)](LICENSE)

Tells your Flutter app whether someone is following a planned route, **also while the app is closed**:
when they make progress, go off-route, come back, and arrive. For Android and iOS.

**[Quick start](#quick-start)** · **[Setup](#setup)** · **[Usage](#usage)** ·
**[Precision](#how-precise-it-is)** · **[Settings](#settings)** · **[Battery](#battery)** ·
**[Troubleshooting](#troubleshooting)** · **[AI agents](#using-an-ai-coding-agent)**

<p align="center">
  <img src="https://raw.githubusercontent.com/byshy/geo_corridor/main/assets/images/trip.svg" alt="A trip along a route: progress while the device moves along, offRoute when it leaves the line, backOnRoute when it joins again, arrived at the end." width="640">
</p>

<details>
<summary><b>Watch the video</b></summary>

[![Watch the geo_corridor video](https://img.youtube.com/vi/CpeFAovJ66g/maxresdefault.jpg)](https://youtu.be/CpeFAovJ66g)

</details>

## Features

- **Works with the app open, in the background or closed**, and goes on
  [after a restart of the phone](#when-the-app-is-closed)
- **Routes of any length**, within the 20 geofences iOS allows
- **[Several routes at once](#several-routes)**, for when the device may take any of them
- **More precise while the app runs**, with locations from [any plugin you like](#passing-locations)
- **Presets** for driving, cycling and walking, with [every value adjustable](#settings)
- **Little setup**: no manifest entries to add on Android. On iOS two texts, two background modes and one call in
  `AppDelegate`

### How it works

You pass the route as a list of coordinates. The package covers it with overlapping geofences, and keeps
only a small window of them registered with the OS. The window moves along with the device, so the app does
not have to run in between.

<p align="center">
  <img src="https://raw.githubusercontent.com/byshy/geo_corridor/main/assets/images/moving_window.svg" alt="A route covered by overlapping geofences. Only the few around the device are registered. When the device moves on, those behind it are removed and new ones ahead are added." width="640">
</p>

The geofences come from
[geofence_foreground_service](https://pub.dev/packages/geofence_foreground_service).
[Behaviour in detail](doc/behaviour.md) explains how it decides.

### When to use this package

It fits when your app knows the route and has to react to leaving it or arriving while it is not open:
deliveries, school buses, shared trips, hikes, a child's way to school. Use something else when you need:

| You need | Use |
|---|---|
| Turn-by-turn directions | A navigation package such as [ferrostar_flutter](https://pub.dev/packages/ferrostar_flutter) |
| A route or a map | Your routing service and map package. This package does not fetch routes or draw anything |
| A recording of where someone went | [flutter_background_geolocation](https://pub.dev/packages/flutter_background_geolocation). Its release builds need a paid license |
| To know about a few places only, not the way between them | [geofence_foreground_service](https://pub.dev/packages/geofence_foreground_service) directly |
| Android 7 or older | This package needs Android 8.0 |
| To notice a wrong turn within meters while the app is closed | With geofences only it takes [hundreds of meters](#how-precise-it-is) |

### Requirements

Flutter 3.44 or newer, and Android 8.0 (`minSdk` 26) or iOS 13 and up. If your Flutter version needs a newer iOS
than that, its minimum applies. iOS 13 and 14 should work but were not tested.

## Quick start

**1. Add the package**, and a way to ask for permissions such as
[permission_handler](https://pub.dev/packages/permission_handler):

```bash
flutter pub add geo_corridor permission_handler
```

**2. Prepare the platforms.** On Android set `minSdk` to 26 or higher. On iOS add the usage descriptions, two
background modes and one call in the app delegate: see [Setup](#setup).

**3. Write a handler and follow a route:**

```dart
import 'package:flutter/widgets.dart';
import 'package:geo_corridor/geo_corridor.dart';
import 'package:permission_handler/permission_handler.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MyApp()); // Your app. Call followRoute() from a button in it.

  // On every start of the app: continues the active trip, if there is one.
  try {
    await GeoCorridor.instance.resume(service: service);
  } on CorridorException catch (e) {
    debugPrint('$e');
  }
}

// Top level, because it runs in a background isolate, with the app open or closed.
@pragma('vm:entry-point')
void callbackDispatcher() {
  GeoCorridor.handleBackground(
    onEvent: (event) async {
      if (event.type == CorridorEventType.offRoute) {
        // Show a notification, call your server...
      }
      return true; // Dealt with. On false it is passed again, 3 times in all.
    },
  );
}

const service = CorridorService(
  callbackDispatcher: callbackDispatcher,
  notificationChannelId: 'route',
  notificationTitle: 'Following your route',
  notificationText: 'You will hear when you leave it',
);

// Replaces the trip that was followed before.
Future<void> followRoute() async {
  if (!await Permission.location.request().isGranted) return;
  if (!await Permission.locationAlways.request().isGranted) return;
  await Permission.notification.request();

  await GeoCorridor.instance.start(
    routes: const [
      [GeoPoint(37.42, -122.08), GeoPoint(37.42, -122.01)], // Latitude, longitude.
    ],
    settings: const CorridorSettings.driving(),
    service: service,
  );
}
```

**4. Try it.** Use a route that begins where you are, or [move the emulator or
simulator](doc/testing.md#moving-an-emulator-or-simulator) along it. On an Android emulator first turn on
**Google Location Accuracy** in the location settings, or `start` throws. No events? See
[Troubleshooting](#troubleshooting).

## Setup

### Android

Set the minimum version to 26 or higher in `android/app/build.gradle.kts` (`minSdk 26` in a `build.gradle`):

```kotlin
android {
    defaultConfig {
        minSdk = 26
    }
}
```

If you set `compileSdk` yourself, it must be 36 or newer. Flutter's default is.

The manifest entries are added for you. Publishing on Google Play? It asks for a
[declaration](https://github.com/byshy/geofence_foreground_service/blob/main/doc/google_play.md) of the
location permissions.

### iOS

The iOS version of your project needs no change: Flutter 3.44 and newer already set 13 or higher. CocoaPods and
Swift Package Manager both work.

**1.** Add this to `ios/Runner/Info.plist`. The user sees the texts:

```xml
<key>NSLocationWhenInUseUsageDescription</key>
<string>Why your app needs the location</string>
<key>NSLocationAlwaysAndWhenInUseUsageDescription</key>
<string>Why your app needs it while closed</string>
<key>UIBackgroundModes</key>
<array>
    <string>fetch</string>
    <string>location</string>
</array>
```

**2.** Add this to `ios/Runner/AppDelegate.swift`:

```swift
import geofence_foreground_service

// in application(_:didFinishLaunchingWithOptions:), before the return
GeofenceForegroundServicePlugin.setPluginRegistrantCallback { registry in
  GeneratedPluginRegistrant.register(with: registry)
}
```

> [!IMPORTANT]
> Keep the call there, also if your app registers its plugins in `didInitializeImplicitFlutterEngine`.
> iOS can start a closed app for a geofence without calling that method, and the event would then be lost.
> The call also lets you use other plugins in `callbackDispatcher`, to show a notification for example.

<details>
<summary>A complete <code>AppDelegate.swift</code></summary>

```swift
import Flutter
import UIKit
import geofence_foreground_service

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeofenceForegroundServicePlugin.setPluginRegistrantCallback { registry in
      GeneratedPluginRegistrant.register(with: registry)
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
  }
}
```

</details>

### Permissions

Your app must ask for these before it starts a route:

| Permission | `permission_handler` | Needed for |
|---|---|---|
| Location | `Permission.location` | Everything. Ask for it first. On Android the user has to allow the *precise* location |
| Location "always" | `Permission.locationAlways` | Android 10 and up: everything. iOS: noticing anything while the app is closed. Android 8 and 9 do not have it: the location permission is enough there |
| Notifications | `Permission.notification` | Android 13 and up: showing the service's notification |

On Android 11 and up the question for "always" opens a settings page, where the user chooses *Allow all the
time*. Explain that first.

On iOS `start` and `resume` with a `service` also show the system's question for "always" if it can still
be asked. With CocoaPods, permission_handler needs
[extra lines in the Podfile](https://pub.dev/packages/permission_handler#setup), or every request is denied
without a dialog.

> [!IMPORTANT]
> **Check for "always" yourself.** `start` throws a `CorridorException` when the OS refuses every geofence. On
> iOS that is only so when the location was denied. It does not throw when the user was not asked yet or chose
> "while in use", and then nothing is noticed while the app is closed.
> [`getGeofencingStatus`](#when-a-permission-is-missing) tells you.

## Usage

### Starting, resuming and stopping

| Call | When |
|---|---|
| `start(routes:, settings:, service:)` | A trip begins. Replaces the active one. Pass `currentLocation` if the device may not be at the start of the route |
| `resume(service:)` | **Every time the app starts**, with the same `service`. Continues the active trip. Returns null when there is none, and the last state with the status `arrived` after arriving |
| `current()` | To show where the device is: distance, remaining distance, status |
| `stop()` | The trip ends before the device has arrived |
| `getGeofencingStatus()`, `onGeofencingStatusChanged` | To learn that a [permission or the location is missing](#when-a-permission-is-missing) |

Arriving ends the trip by itself. Its last state stays available in `current()` until `stop` or the next
`start`. Until then the route and the position on it are
[stored](doc/behaviour.md#what-is-stored) in the app's private files.

`start` and `resume` throw a `CorridorException` when the service cannot start. When the OS
refuses every geofence, `start` throws and ends the earlier trip as well, but `resume` does not throw: look at
`isFullyMonitored`.
An `ArgumentError` means a route or setting that cannot work, and nothing has changed then.

### Events

| `event.type` | Meaning |
|---|---|
| `progress` | The device moved along the route, in either direction. The first one means it joined the route |
| `offRoute` | It left the route. With several routes: all of them |
| `backOnRoute` | It is on the route again |
| `arrived` | It reached the end. Tracking has stopped |

An event also has `distanceMeters`, `remainingMeters` and `fraction` along the route, `offsetMeters` from the
line when known, `time`, `source` and [`routeIndex`](#several-routes).

They arrive in two places:

| Noticed by | `events` stream | `handleBackground` |
|---|---|---|
| A geofence, app open | ✅ | ✅ |
| A geofence, app closed | – | ✅ |
| A location you passed | ✅ | – |

To notify someone once, whether the app is open or not, handle geofence events in `handleBackground`
and only those with `event.source == CorridorEventSource.location` in the stream.

The handler:

- must be called from a top-level or static function with `@pragma('vm:entry-point')`.
- runs in another isolate, so it sees none of your app's variables. Read what it needs from storage.
- should be quick: iOS gives about 30 seconds.
- returns `true` when the event was dealt with. On `false` or an error the event is passed again together
  with the next one, 3 times in all. After `arrived` nothing follows, so it is tried again at once. Save what
  must not be lost, such as a call to your server without a connection.

### Passing locations

While the app runs you can pass locations for more precision. `position` is one of
[geolocator](https://pub.dev/packages/geolocator) here, but any plugin will do:

```dart
GeoCorridor.instance.events.listen((event) => print(event));

await GeoCorridor.instance.addLocation(
  LocationFix(
    point: GeoPoint(position.latitude, position.longitude),
    timestamp: position.timestamp,
    accuracyMeters: position.accuracy,
  ),
);
```

### When a permission is missing

The user can take a permission away or turn location off during a trip, and then nothing is noticed.
`onGeofencingStatusChanged` gives the current status first and then every change. Listen to it on every start of
the app, and call `resume` when the problem is solved:

```dart
var hadProblem = false;

GeoCorridor.instance.onGeofencingStatusChanged.listen((status) async {
  if (!status.canMonitorZones) {
    hadProblem = true;
    showProblems(status.problems); // yours: explain it, and offer the app's settings
  } else if (hadProblem) {
    hadProblem = false;
    await GeoCorridor.instance.resume(service: service);
  }
});
```

`problems` can have `locationPermissionMissing`, `backgroundPermissionMissing` (not "always"),
`preciseLocationMissing` and `locationTurnedOff`. `getGeofencingStatus()` gives the status once, for example to
check it before `start`.

Android ends the app when a permission is taken away, so your code finds out when the app is next opened. The
status does not cover Google Location Accuracy on Android.

### Several routes

When the device may take any of a few routes, pass them all:

```dart
await GeoCorridor.instance.start(routes: [highway, oldRoad, alongTheCoast], service: service);
```

<p align="center">
  <img src="https://raw.githubusercontent.com/byshy/geo_corridor/main/assets/images/several_routes.svg" alt="Two routes share a road, split, and end at the same place. When the device changes from one to the other, a progress event says so." width="640">
</p>

They are one trip, with the same events as a single route:

- `event.routeIndex` is the route the device is on, by its place in your list. `distanceMeters` and
  the other distances are along that one.
- When it takes another route you get a `progress` event with `previousRouteIndex` set. If it left all
  of them in between, that is on `backOnRoute`, and if it arrives right away on `arrived`.
- `offRoute` comes when it has left all of them.
- `arrived` comes at the end of the route it is on, and ends the trip.

Where routes share a road nobody can tell which one the device is on. It stays on the one it was on,
and at the start on the first in your list, until it clearly leaves that one. So **put the most likely
route first, and let all of them run to the destination**: one that stops halfway ends the trip there if
the device is on it.

The routes share the geofences in `maxActiveFences`. Those the device is not on keep 3 each. More
routes means fewer geofences ahead, so a fast device is followed less closely while the app is closed.
20 geofences are enough for 6 routes; on Android you can raise it to 100.

### Geofences of your own

An app has one geofence handler, so let this package pass yours on:

```dart
GeoCorridor.handleBackground(
  onEvent: ...,
  onOtherGeofence: (event) async => true, // Your own geofences.
);
```

- iOS allows 20 geofences for the whole app, Android 100. This package uses up to 20 by default, which is all of
  them on iOS. Lower `maxActiveFences` by the number you use.
  When the OS refuses some, tracking goes on with the rest and `current()` says `isFullyMonitored: false`.
- Leave out `service` if you start the plugin's service yourself. Otherwise it stops with the route. On iOS
  the package then does not [restart it](doc/behaviour.md#ios-in-the-background) either. The
  `callbackDispatcher` you pass to the plugin must be the one that calls `GeoCorridor.handleBackground`.
- Ids that begin with `geo_corridor/` belong to this package. `removeAllGeoFences` removes them too;
  call `resume()` after it.

## How precise it is

| | Leaving the route is noticed |
|---|---|
| With `addLocation` | about `toleranceMeters` from the line, after 3 locations in a row, their accuracy considered |
| With geofences only | after the device has left the last geofence it was in |

**With `addLocation`,** how often you pass a location matters: at 100 km/h with one every 5 seconds, three
in a row take more than 400 m. Ask your location plugin for a shorter interval when driving.

**With geofences only,** count on hundreds of meters and up to a few minutes. The OS decides when to
report a geofence, and phones do not detect small ones reliably. A detour that stays inside the
geofences, or a short one on iOS, can go unnoticed. `detectionMeters` of `current()` is a rough guide: the tolerance
while you pass locations, otherwise the radius of a geofence.

## Settings

Start from a preset and change what you need with `copyWith`:

```dart
final settings = const CorridorSettings.driving().copyWith(toleranceMeters: 80);
```

| | `driving` | `cycling` | `walking` | |
|---|---|---|---|---|
| `toleranceMeters` | 50 | 35 | 25 | Distance from the line that still counts as on it. At most `fenceRadiusMeters` |
| `fenceRadiusMeters` | 250 | 150 | 120 | Below 100 to 150 is unreliable on most phones, so `walking` is near the limit |
| `fenceSpacingMeters` | 400 | 220 | 160 | Less than twice the radius |
| `arrivalRadiusMeters` | 150 | 100 | 100 | How close to the end counts as arrived |
| `progressIntervalMeters` | 1000 | 500 | 200 | Distance between two `progress` events |
| `maxActiveFences` | 20 | 20 | 20 | Geofences registered at once. From `fencesBehind` + 3 to 100 |
| `fencesBehind` | 2 | 2 | 2 | Kept behind the device, for when it turns around |
| `offRouteConfirmations` | 3 | 3 | 3 | Locations in a row before `offRoute`. Two are enough when geofences report them far off the route |
| `maxFixAge` | 2 min | 2 min | 2 min | Older locations are ignored |

`CorridorService` has the settings of the background service:

| | Default | |
|---|---|---|
| `callbackDispatcher` | required | The function that calls `handleBackground` |
| `notificationChannelId`, `notificationTitle`, `notificationText` | required | The notification Android shows while a route is followed. Not empty, on iOS either |
| `notificationIcon` | app icon | Its icon and color |
| `serviceId` | set by the plugin | The id of the notification |
| `locationUpdateMode` | `highAccuracy` | How much the service [asks for the location](#battery) |
| `androidLocationInterval` | 5 seconds | How often `highAccuracy` does that on Android. At least 1 second |

## When the app is closed

| | Android | iOS |
|---|---|---|
| Swiped away, or killed by the system | Continues | Continues |
| Phone restarted | Continues | Continues after the first unlock |
| Force stop in the settings | Continues when the app is opened and calls `resume` | – |
| App updated | Continues, on some phones once the app is opened | Continues |

Some Android brands stop background apps on their own, see [dontkillmyapp.com](https://dontkillmyapp.com).

## Battery

While a route is followed the service also asks for locations. To use less battery, pass another
`locationUpdateMode` to `CorridorService`:

| | Android | iOS |
|---|---|---|
| `highAccuracy` (default) | High accuracy, every 5 s | Best accuracy. Keeps the app running after iOS started it |
| `balanced` | Balanced, every 60 s | 100 m accuracy |
| `off` | None | None |

- **On Android** a longer `androidLocationInterval` is the smaller step, but it
  [can skip geofences](doc/behaviour.md#android-in-the-background). With `balanced` or `off`
  Android can notice geofences minutes later, and a fast device can be past several of them by then.
- **On iOS** `balanced` and `off` let the system suspend the closed app about 10 seconds after each geofence
  event. Routes are then followed much less closely.

Try it on a real phone with the speed you expect. The service, and with it the battery use, ends when the
device arrives or you call `stop`.

## Troubleshooting

| Symptom | Likely cause |
|---|---|
| `start` throws a `CorridorException` | The location permission is missing or not precise, or the location is off. On Android also Google Location Accuracy |
| Nothing is noticed while the app is closed | "Always" was not granted, or on iOS the `AppDelegate` call is missing |
| It stops working after a while on Android | The phone's battery settings, or the user force stopped the app |
| `isFullyMonitored` is false | The OS refused some geofences, often because the app uses many itself |
| The handler never runs | `callbackDispatcher` is not top level, or lacks `@pragma('vm:entry-point')` |

[The troubleshooting guide](doc/troubleshooting.md) has more. To see every decision the package makes:

```dart
GeoCorridor.logger = (line) => myLogFile.add(line);
```

Set it in `main` and in your `callbackDispatcher`: they run in different isolates. The lines contain
locations, so do not collect them without telling your users.

## Using an AI coding agent

The package ships an [agent skill](skills/geo-corridor-integration/SKILL.md) that teaches a coding agent to
set it up on both platforms and to avoid the usual mistakes. Install it into your project with the Dart
team's [skills](https://pub.dev/packages/skills) tool:

```bash
dart run skills@ get geo_corridor --all
```

## How it is tested

Unit tests simulate drives, also with the app closed and with random detours. A
[test app](example/integration_test/drive.dart) is driven along a route with a detour on Android 8.0,
9 and 16 emulators and an iOS 26.5 simulator: with the app open, killed and reopened, and on Android also swiped
away, force stopped and after a reboot. The rough locations of one real drive were replayed on a Samsung
phone. Real drives with one Samsung phone (Android 17) and one iPhone (iOS 18.1) in a city covered the app
open, swiped away, and closed after a reboot. Highway speeds and other phone brands were not tested on the
road yet. The start of a closed iOS app [without a scene](doc/behaviour.md#ios-in-the-background) was only
simulated, on a simulator and on that iPhone.

## Upgrading

The [upgrade notes](doc/upgrading.md) list what to check, and the [changelog](CHANGELOG.md) has every change.
