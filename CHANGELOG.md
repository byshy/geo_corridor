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
