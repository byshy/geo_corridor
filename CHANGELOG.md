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
