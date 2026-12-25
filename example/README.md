# geo_corridor example

`lib/main.dart` follows a route of 5 km north from where you are, and lists what is noticed. Choose "always" when it
asks for the location, or nothing is noticed while the app is closed.

`ios/Runner/AppDelegate.swift` has the call every iOS app needs, see the
[iOS setup](https://github.com/byshy/geo_corridor#ios).

`integration_test/drive.dart` is the app that `tool/run_e2e.py` drives along a route on an emulator
or simulator, with the app open and closed.
