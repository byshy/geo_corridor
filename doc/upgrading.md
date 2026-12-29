# Upgrading

The [changelog](../CHANGELOG.md) has the full list of changes.

## From 0.2.4

No code changes are required. You can now [tell the user](../README.md#when-a-permission-is-missing) when a missing
permission keeps the trip from being followed, and continue it afterwards.

## From 0.2.3

No code changes are required. With the app closed, `offRoute` can come earlier than before.

## From 0.2.2

No code changes are required. After the update, open the app once during a trip that was started before it: iOS
then keeps the app running again after a start without a scene.

## From 0.2.1

- **iOS: add the call to `AppDelegate`**, as in the [iOS setup](../README.md#ios). Without it, an event is lost
  when iOS starts the closed app without a scene.
- **iOS uses more battery with the app closed**, because the app now keeps running until the trip ends. In return
  the route is followed much more closely. `balanced` and `off` do not do this.
- **Android asks for a location every 5 seconds**, was 20, with `highAccuracy`. Pass
  `androidLocationInterval: const Duration(seconds: 20)` to `CorridorService` for the old interval.
- **Android: the `backgroundColor` of `notificationIcon` now has an effect.** Remove it if you prefer the old look.
- **Android 8.0 and 9 work now.** You can lower `minSdk` to 26. Nothing changes if you keep a higher one.
- A trip that was started with 0.2.1 goes on after the update. Open the app once, so that `resume` also covers a
  start without a scene.

## From 0.1.0

- **`start` takes a list of routes.** Change `route: points` to `routes: [points]`.
- A trip that was started with 0.1.0 goes on after the update.
