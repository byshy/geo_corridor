# geo_corridor

Tells your Flutter app whether someone is following a planned route, **also while the app is closed**:
when they make progress, go off-route, come back, and arrive. For Android and iOS.

[![Watch the geo_corridor video](https://img.youtube.com/vi/CpeFAovJ66g/maxresdefault.jpg)](https://youtu.be/CpeFAovJ66g)

You pass the route as a list of coordinates. The package keeps a small window of OS geofences around
the device and moves it along the route, so a route of any length fits in the 20 geofences iOS allows.

- **Works with the app open, in the background or closed**, and goes on after a restart of the phone
- **Several routes at once**, for when the device [may take any of them](#several-routes)
- **More precise while the app runs**, with locations from [any plugin you like](#how-precise-it-is)
- **Presets** for driving, cycling and walking, with [every value adjustable](#settings)
- **No manifest entries to add on Android**, and no `AppDelegate` changes on iOS

Geofences come from
[geofence_foreground_service](https://pub.dev/packages/geofence_foreground_service).

## When to use this package

It fits when your app knows the route and has to react to leaving it or arriving while it is not open:
deliveries, school buses, shared trips, hikes, a child's way to school.

Use something else when you need:

- **Turn-by-turn directions.** A navigation package such as
  [ferrostar_flutter](https://pub.dev/packages/ferrostar_flutter) gives them.
- **A route or a map.** This package does not fetch routes or draw anything. Bring the route from your
  routing service, and draw it with your map package.
- **A recording of where someone went.**
  [flutter_background_geolocation](https://pub.dev/packages/flutter_background_geolocation) does that.
  Its release builds need a paid license.
- **To know about a few places only**, not the way between them. Use
  [geofence_foreground_service](https://pub.dev/packages/geofence_foreground_service) directly.
- **To notice a wrong turn within meters while the app is closed.** With geofences only it takes
  [hundreds of meters](#how-precise-it-is).

## Setup

**Android** (10 and up): set `minSdk = 29`. The manifest entries are added for you.

**iOS** (15 and up): add this to `Info.plist`. `AppDelegate` needs no changes.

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

Your app must ask for location access **"always"**, and for notifications on Android 13 and up, before
it starts a route. On iOS `start` and `resume` with a `service` also show the system's question for
"always" if it can still be asked. [permission_handler](https://pub.dev/packages/permission_handler)
can ask for all of them.

## Quick start

```dart
import 'package:geo_corridor/geo_corridor.dart';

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

// Call this every time the app starts. Continues the active route, if there is one.
Future<void> continueRoute() async {
  final progress = await GeoCorridor.instance.resume(service: service);
  print(progress ?? 'No active route');
}

// Request the permissions first. Replaces the route that was followed before.
Future<void> followRoute() => GeoCorridor.instance.start(
  routes: const [
    [GeoPoint(37.42, -122.08), GeoPoint(37.42, -122.01)], // Latitude, longitude.
  ],
  settings: const CorridorSettings.driving(),
  service: service,
);
```

`start` throws a `CorridorException` when the OS refuses every geofence, for example without any
location permission. On iOS it does not throw when the app may only use the location "while in use",
and then nothing is noticed while the app is closed. So check for "always" yourself.

`stop` ends the trip before the device has arrived:

```dart
await GeoCorridor.instance.stop();
```

While the app runs you can listen to events, and pass locations for more precision. `position` is
one of [geolocator](https://pub.dev/packages/geolocator) here, but any plugin will do:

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

### Which events go where

| Noticed by | `events` stream | `handleBackground` |
|---|---|---|
| A geofence, app open | ✅ | ✅ |
| A geofence, app closed | – | ✅ |
| A location you passed | ✅ | – |

To notify someone once, whether the app is open or not, handle geofence events in `handleBackground`
and only those with `event.source == CorridorEventSource.location` in the stream.

## Several routes

When the device may take any of a few routes, pass them all:

```dart
await GeoCorridor.instance.start(routes: [highway, oldRoad, alongTheCoast], service: service);
```

They are one trip, with the same events as a single route:

- `event.routeIndex` is the route the device is on, by its place in your list. `distanceMeters` and
  the other distances are along that one.
- When it takes another route you get a `progress` event with `previousRouteIndex` set. If it left all
  of them in between, that is on `backOnRoute`, and if it arrives right away on `arrived`.
- `offRoute` comes when it has left all of them.
- `arrived` comes at the end of the route it is on, and ends the trip.

Where routes share a road nobody can tell which one the device is on. It stays on the one it was on,
and at the start on the first in your list, until it clearly leaves that one. So put the most likely
route first, and let all of them run to the destination: one that stops halfway ends the trip there if
the device is on it.

The routes share the geofences in `maxActiveFences`. Those the device is not on keep 3 each. More
routes means fewer geofences ahead, so a fast device is followed less closely while the app is closed.
20 geofences are enough for 6 routes; on Android you can raise it to 100.

## How precise it is

| | Leaving the route is noticed |
|---|---|
| With `addLocation` | about `toleranceMeters` from the line, after 3 locations in a row |
| With geofences only | after the device has left the last geofence it was in |

How often you pass a location matters: at 100 km/h with one every 5 seconds, three in a row take
more than 400 m. Ask your location plugin for a shorter interval when driving.

With geofences only, count on hundreds of meters and up to a few minutes. The OS decides when to
report a geofence, and phones do not detect small ones reliably. A detour that stays inside the
geofences can go unnoticed. `current()` gives the precision of the moment in `detectionMeters`.

## Settings

Start from a preset and change what you need with `copyWith`.

| | `driving` | `cycling` | `walking` | |
|---|---|---|---|---|
| `toleranceMeters` | 50 | 35 | 25 | Distance from the line that still counts as on it |
| `fenceRadiusMeters` | 250 | 150 | 120 | Below 100 to 150 is unreliable on most phones |
| `fenceSpacingMeters` | 400 | 220 | 160 | Less than twice the radius |
| `arrivalRadiusMeters` | 150 | 100 | 100 | How close to the end counts as arrived |
| `progressIntervalMeters` | 1000 | 500 | 200 | Distance between two `progress` events |
| `maxActiveFences` | 20 | 20 | 20 | Geofences registered at once |
| `fencesBehind` | 2 | 2 | 2 | Kept behind the device, for when it turns around |
| `offRouteConfirmations` | 3 | 3 | 3 | Locations in a row before `offRoute` |
| `maxFixAge` | 2 min | 2 min | 2 min | Older locations are ignored |

**Does your app have geofences of its own?** iOS allows 20 for the whole app, Android 100. Lower
`maxActiveFences` by the number you use. When the OS refuses some, tracking goes on with the rest and
`current()` says `isFullyMonitored: false`.

## When the app is closed

| | Android | iOS |
|---|---|---|
| Swiped away, or killed by the system | Continues | Continues |
| Phone restarted | Continues | Continues after the first unlock |
| Force stop in the settings | Continues when the app is opened and calls `resume` | – |
| App updated | Continues, on some phones once the app is opened | Continues |

Some Android brands stop background apps on their own, see [dontkillmyapp.com](https://dontkillmyapp.com).

## Battery

While a route is followed the service also asks for locations, on Android every 20 seconds. To use
less battery, pass another `locationUpdateMode` to `CorridorService`:

| | Android | iOS |
|---|---|---|
| `highAccuracy` (default) | High accuracy, every 20 s | Best accuracy |
| `balanced` | Balanced, every 60 s | 100 m accuracy |
| `off` | None | None |

With `balanced` or `off` Android can notice geofences minutes later. A fast device can be past
several of them by that time, so try it on a real phone with the speed you expect.

## Using geofence_foreground_service yourself as well

An app has one geofence handler, so let this package pass yours on:

```dart
GeoCorridor.handleBackground(
  onEvent: ...,
  onOtherGeofence: (event) async => true, // Your own geofences.
);
```

- Leave out `service` if you start the plugin's service yourself. Otherwise it stops with the route.
- Ids that begin with `geo_corridor/` belong to this package. `removeAllGeoFences` removes them too;
  call `resume()` after it.

## Finding out what happened

```dart
GeoCorridor.logger = (line) => myLogFile.add(line);
```

Set it in `main` and in your `callbackDispatcher`: they run in different isolates. It gets a line for
every location and geofence event, what was decided, and which geofences changed. The lines contain
locations, so do not collect them without telling your users.

## Good to know

- One trip at a time. It can have several routes.
- `progress` is also sent when the device moves back along the route. Direction is not judged.
- The route and the position on it are stored in the app's private files until `stop()`.
