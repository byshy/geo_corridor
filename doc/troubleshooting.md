# Troubleshooting

Start with the log of the package. It has a line for every location and geofence event, what was decided, and
which geofences changed:

```dart
GeoCorridor.logger = (line) => myLogFile.add(line);
```

Set it in `main` and in your `callbackDispatcher`. The lines contain locations: leave them out when you share a
log in public.

## `start` throws

| Error | Meaning and fix |
|---|---|
| `CorridorException: The OS refused every geofence` | The location permission is missing or not precise, the location is off, on Android Google Location Accuracy is off, or the app uses all geofences itself |
| `CorridorException: The geofence service did not start` | `callbackDispatcher` is not a top-level or static function, or a notification text is empty |
| `Invalid argument(s): CorridorSettings: ...` | Values that cannot work together, such as a `fenceSpacingMeters` of twice the radius or more. The message says which. `maxActiveFences must be at least ...` means too few for the number of routes |
| `Invalid argument (route): is not a valid position` | Often latitude and longitude were swapped. GeoJSON has the longitude first |
| `needs at least two different points`, `needs at least one route` | The route is empty, or all its points are the same |
| `Invalid argument (androidLocationInterval)` | It must be at least 1 second |

`resume` with a `service` can throw the second one too.

The iOS app **crashes** instead? The `location` background mode is missing in `Info.plist`.

## Nothing is noticed while the app is closed

**On both platforms**

- The user allowed the location only "while using the app", took the permission away, or turned location off. On iOS
  `start` does not throw then. Show what
  [`onGeofencingStatusChanged`](../README.md#when-a-permission-is-missing) reports.
- `callbackDispatcher` lacks `@pragma('vm:entry-point')`, or something else in it sets a geofence handler. Use
  [`onOtherGeofence`](../README.md#geofences-of-your-own) for your own geofences.
- You expect events in the `events` stream. It only works while the app runs. Use `handleBackground`.

**On iOS**

- `setPluginRegistrantCallback` is missing in `application(_:didFinishLaunchingWithOptions:)`.
- It is a debug build on an iPhone. iOS does not start those in the background.
- The app does not call `resume(service: ...)` when it starts, so iOS
  [suspends it](behaviour.md#ios-in-the-background) after each event.
- The phone was restarted and not unlocked yet.

**On Android**

- The user force stopped the app. Nothing runs until it is opened.
- The user did not choose *Allow all the time*. The service then stops.
- The brand's battery settings stop background apps, see [dontkillmyapp.com](https://dontkillmyapp.com).

## Events come late

- With geofences only, hundreds of meters and up to a few minutes are
  [normal](../README.md#how-precise-it-is).
- `locationUpdateMode` is `balanced` or `off`.
- `androidLocationInterval` is long for the speed. See
  [Android in the background](behaviour.md#android-in-the-background).
- Another handler is still running. They run one at a time.
- Android 12 or newer killed the service. It comes back with the next geofence event.

## `offRoute` without leaving the route

- The line is too coarse. If your routing service simplifies the route, its line can be further from the road than
  `toleranceMeters`. Ask it for the full geometry, or raise the tolerance.
- Poor GPS, right after a restart of the phone for example. `backOnRoute` then follows shortly.

## `offRoute` does not come

- The detour was too small or too short. With geofences only, one that stays within `fenceRadiusMeters` of the line
  can go unnoticed. On iOS a larger one can too: it reports leaving a geofence only well outside it. On an iPhone,
  the first report came about 230 m from the line, with a radius of 80 m.
- The device is on another one of [several routes](../README.md#several-routes).

## A handler cannot use another plugin on iOS

Call `setPluginRegistrantCallback` in the [`AppDelegate`](../README.md#ios). It registers your plugins for
the background handler too.

## Still stuck?

[Open an issue](https://github.com/byshy/geo_corridor/issues) with the platform and OS version, the versions of the
package and Flutter, your settings, and the log without the coordinates.
