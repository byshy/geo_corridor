# Behaviour in detail

How the package decides, and what the OS does in the less obvious cases. The [README](../README.md) covers
the everyday use.

- [The window of geofences](#the-window-of-geofences)
- [On or off the route](#on-or-off-the-route)
- [Arriving](#arriving)
- [Restarts and updates](#restarts-and-updates)
- [iOS in the background](#ios-in-the-background)
- [Android in the background](#android-in-the-background)
- [What is stored](#what-is-stored)

## The window of geofences

The route is covered by circles with `fenceRadiusMeters`, one every `fenceSpacingMeters`. With the driving
preset that is a circle of 250 m every 400 m, so neighbours overlap.

- At most `maxActiveFences` are registered at once: `fencesBehind` behind the device, the rest ahead. With the
  driving preset 20 of them cover about 7 km.
- Every geofence event and every location you pass moves the window.
- Near the end one more circle with `arrivalRadiusMeters` is added, within the same limit.
- While the device is away from the route, one circle around the device tells when it moves on, and the
  others wait where it would most likely join again.

If the OS refuses some, the package continues with the rest, says so with `isFullyMonitored: false`, and tries
again with a later event. On iOS it does not notice that the user has not allowed the location yet, so ask for the
permission before `start`.

## On or off the route

**With locations you pass:** the device is off the route when `offRouteConfirmations` locations in a row are
further than `toleranceMeters` from the line. The accuracy of a location is given the benefit of the doubt:
one that is 60 m off, ±20 m, still counts as on a route with a tolerance of 50 m.

**With geofences only:** the device is off the route when it has left the last geofence it was in. When the
event comes with a location, that is checked against the line too. Before it has left the last one, locations in a row
that are off the route count as well: `offRouteConfirmations` of them, or two when the last is further from the line
than `toleranceMeters` and `fenceRadiusMeters` together.

**Joining the route** takes a location within `toleranceMeters` of the line. A rough one that only might be on it
counts when the device enters a geofence of the route at the same time, because with the app closed nothing better
may come. On a loop that was not started yet, the geofences at its end do not count. A location that several
geofences report at once counts once.

Locations older than `maxFixAge` are ignored. A location that the app passed less than a minute ago counts more
than a geofence without one.

Where a route crosses itself, or goes out and back along the same road, the package takes the place that
needs the least travel from where the device was.

## Arriving

The device has arrived when it is within `arrivalRadiusMeters` of the end of the route it is on. A round trip,
which ends near its start, does not arrive before most of it was travelled.

Arriving removes the geofences and stops the service, if the package started it.

## Restarts and updates

The route and the position on it are saved with every change, so any of these can happen halfway:

- **The app is killed or swiped away.** The geofences stay registered with the OS, which starts the app for
  the next event.
- **The phone restarts.** iOS keeps the geofences and reports them after the first unlock. On Android the plugin
  registers them again.
- **The app is updated.** Android drops the geofences and the plugin registers them again. Some phones (seen
  on Samsung) do not tell an app that was open during its update, and then this happens when it is opened.
- **Force stop on Android.** Nothing runs until the user opens the app. `resume` then registers the geofences
  again.
- **The user takes the permission away.** Nothing is noticed from then on. Android also ends the app, and the
  service stops. The trip is kept: once the permission is back,
  [`resume` continues it](../README.md#when-a-permission-is-missing).

`resume` always registers all of them again and works out where the device is, so call it on every start of the
app.

## iOS in the background

When iOS starts the closed app for a geofence, it suspends it again after about 10 seconds, unless the service
is started again with `highAccuracy`. The app then keeps running and getting locations until the trip ends, so
the next geofences are noticed much sooner. Who starts it again depends on how iOS started the app:

| iOS starts the app | What starts the service again |
|---|---|
| Normally: `main` runs | Your call of `resume(service: ...)` |
| Without a scene: `main` does not run, only `callbackDispatcher` does | The plugin, before the event is passed |

For the second case:

- `setPluginRegistrantCallback` has to be in the [`AppDelegate`](../README.md#ios). Without it the event is lost.
- The plugin finds your `callbackDispatcher` by its name and file. When an update of your app renames or moves
  it, geofence events are lost until the app is opened and calls `resume`.

With `highAccuracy` iOS can also start a closed app after it moved about 500 meters.

How much it matters: on a drive with version 0.2.1 and `geofence_foreground_service` 1.8.0, where iOS still
suspended the app, the first event after swiping it away came after 10 of 13 km. On a shorter drive in a city
with the changes of 1.9.0, the same phone reported every geofence. Highway speeds were not tested yet. The
start without a scene was only simulated, because iOS decides when it happens. With `main` skipped, an iPhone 11
(iOS 18.1) suspended the app after about 20 seconds when nothing started the service again. When the plugin did, the
app ran until the test ended after 96 seconds. On that phone iOS connected a scene in all 19 starts for a geofence that
we caused, also after the app was swiped away.

## Android in the background

A foreground service with a notification keeps the location coming. When Android 12 or newer kills that service,
it comes back only with the next geofence event or when the app is opened. Google Play services checks the geofences
with these locations: at most every 5 seconds with `highAccuracy`, or every
`androidLocationInterval`, and only after about 100 m of movement. A geofence that
the device crosses between two locations gives no event.

The distance between two locations should stay well below the width of a geofence, which is twice
`fenceRadiusMeters`. The device covers in one interval:

| Interval | At 50 km/h | At 100 km/h |
|---|---|---|
| 5 s | 70 m | 140 m |
| 20 s | 280 m | 560 m |

With the driving preset a geofence is 500 m wide. On a city drive with a closed app, 20 seconds noticed 14 of 18
geofences and 5 seconds all 18.

Google Location Accuracy has to be on in the location
settings of the phone, or no geofence can be added.

## What is stored

The active route, the settings, the position on the route and events that your handler has not finished are kept
in the app's private files until `stop()` or the next `start`, also after arriving. Call `stop()` then if you
want them gone.

The package sends no data anywhere. The files are in the app's support directory, in the folder
`geo_corridor`. A backup of the phone can include them, so exclude that folder if you do not want that.
