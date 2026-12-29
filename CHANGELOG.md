## 0.2.5

- New `getGeofencingStatus` and `onGeofencingStatusChanged`: whether a missing permission or location being
  turned off keeps the route from being followed. See
  [When a permission is missing](https://github.com/byshy/geo_corridor#when-a-permission-is-missing).
- Uses `geofence_foreground_service` 1.11.0. On Android geofences that were added or registered again while
  location was off now work once it is on, and the service no longer crashes when it starts while location is
  off, for example after a restart of the phone.

## 0.2.4

- With the app closed, a detour far off the route is noticed sooner, and more often on iOS, which can report
  leaving the last geofence late or never. Two locations in a row that geofences report are now enough when
  both are off the route and the last is further from it than `toleranceMeters` and `fenceRadiusMeters`
  together, its accuracy considered. This took three. Locations you pass still take `offRouteConfirmations`.

## 0.2.3

- A device that stands next to the route no longer counts as on it because of one rough location. This gave
  a `progress` and then an `offRoute` before the trip had begun, for example right after a restart of the
  phone. Entering a geofence of the route still counts with a rough location, unless it is at the end of a
  loop that was not started yet.
- A location that several geofences report at once counts once towards `offRoute`, not once for each.
- Uses `geofence_foreground_service` 1.10.0. On iOS the plugin now starts the service again itself when iOS
  starts the closed app, so the package no longer does. For a trip that was started with an earlier version,
  open the app once.
- The package has a logo, shown as its thumbnail on pub.dev.

## 0.2.2

- iOS setup: call `GeofenceForegroundServicePlugin.setPluginRegistrantCallback` in `AppDelegate`, as
  shown in the README. Without it, an event is lost when iOS starts the closed app without a scene.
- iOS: the app also keeps running after such a start, where `main` does not run and nothing calls
  `resume`. The background handler now starts the service again. For a trip that was started
  with an earlier version, open the app once.
- iOS: with `highAccuracy` (the default) the app keeps running after iOS started it for a geofence, so
  a route is followed much more closely while the app is closed. This uses more battery until the route
  ends.
- Android: with `highAccuracy` the service asks for a location every 5 seconds, was 20. Far fewer
  small geofences are skipped while the app is closed. This can use more battery.
- New `CorridorService.androidLocationInterval` to choose that interval, for example 20 seconds as
  before.
- Android: `NotificationIconData.backgroundColor` now colors the notification icon. It had no effect
  before.
- Uses `geofence_foreground_service` 1.9.0.
- Supports Android 8.0 and 9: `minSdk` 26 is enough, was 29.
- iOS 13 is enough with a Flutter version that supports it. The README asked for 15.
- New README with diagrams, guides in `doc/` on behaviour, testing, troubleshooting and upgrading, and
  an agent skill that teaches AI coding agents to integrate the package.

## 0.2.1

- Leaving a road that several routes share, with the app closed, no longer reports a change to another
  route just before `offRoute`. `routeIndex` of that `offRoute` is now the route the device was on.
- `offRoute` is no longer missed when the last geofence is left without a usable location, shortly
  after a location that was already off the route.
- Uses `geofence_foreground_service` 1.8.0.
- The README has a complete quick start, and explains when to use the package, what it costs in
  battery, and that some phones continue only once the app is opened after an update.
- New package description and topics on pub.dev.

## 0.2.0

- **Breaking:** `start` takes a list of routes. Change `route: points` to `routes: [points]`.
- Follow several routes as one trip: `offRoute` comes only when the device has left all of them.
- `routeIndex` on events and progress tells which route the device is on, `previousRouteIndex` that it
  changed to another one.
- A trip that was started with 0.1.0 goes on after the update.

## 0.1.0

- First release: follow one route with a moving window of geofences, also while the app is closed.
- Events `progress`, `offRoute`, `backOnRoute` and `arrived`.
- Presets for driving, cycling and walking, every value adjustable.
- `GeoCorridor.logger` to follow every decision.
- `addLocation` for more precision while the app runs.
