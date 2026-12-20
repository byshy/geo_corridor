# geo_corridor

Tells your app whether someone is following a route, **also while the app is closed**.

[![Watch the geo_corridor video](https://img.youtube.com/vi/CpeFAovJ66g/maxresdefault.jpg)](https://youtu.be/CpeFAovJ66g)

You pass the route as a list of coordinates. The package keeps a small window of OS geofences around
the device and moves it along the route, so a route of any length fits in the 20 geofences iOS allows.
It tells you when the device makes progress, leaves the route, comes back, and arrives.

It does not fetch routes, draw maps or ask for permissions. Geofences come from
[geofence_foreground_service](https://pub.dev/packages/geofence_foreground_service).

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
it starts a route. [permission_handler](https://pub.dev/packages/permission_handler) can do that.

## Use

```dart
// Top level. Runs for every geofence event, with the app open or closed.
@pragma('vm:entry-point')
void callbackDispatcher() {
  GeoCorridor.handleBackground(
    onEvent: (event) async {
      if (event.type == CorridorEventType.offRoute) {
        // Show a notification, call your server...
      }
      return true; // Dealt with. On false it is passed again, 3 times at most.
    },
  );
}

const service = CorridorService(
  callbackDispatcher: callbackDispatcher,
  notificationChannelId: 'route',
  notificationTitle: 'Following your route',
  notificationText: 'You will hear when you leave it',
);

final corridor = GeoCorridor.instance;

// Every time the app starts: continues the active route, if there is one.
final progress = await corridor.resume(service: service);

// Follow a route, or several. Replaces what was followed before.
await corridor.start(
  routes: const [
    [GeoPoint(37.42, -122.08), GeoPoint(37.42, -122.01)],
  ],
  settings: const CorridorSettings.driving(),
  service: service,
);

// While the app runs.
corridor.events.listen((event) => print(event));

// Optional: pass locations from any plugin for more precision.
corridor.addLocation(
  LocationFix(
    point: GeoPoint(position.latitude, position.longitude),
    timestamp: position.timestamp,
    accuracyMeters: position.accuracy,
  ),
);

await corridor.stop();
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
await corridor.start(routes: [highway, oldRoad, alongTheCoast], service: service);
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
| App updated | Continues | Continues |

Some Android brands stop background apps on their own, see [dontkillmyapp.com](https://dontkillmyapp.com).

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
