import 'package:flutter_test/flutter_test.dart';
import 'package:geo_corridor/geo_corridor.dart';

void main() {
  test('events survive being saved', () {
    for (final (offset, id) in [(null, 0), (12.5, 2)]) {
      final event = CorridorEvent(
        type: CorridorEventType.offRoute,
        source: CorridorEventSource.geofence,
        time: DateTime.utc(2026, 1, 2, 3),
        distanceMeters: 250,
        routeLengthMeters: 1000,
        offsetMeters: offset,
        routeIndex: id,
        previousRouteIndex: id,
      );
      final copy = CorridorEvent.fromJson(event.toJson());
      expect(copy.toJson(), event.toJson());
      expect((copy.routeIndex, copy.previousRouteIndex), (id, id));
      expect(copy.time, event.time);
      expect(copy.remainingMeters, 750);
      expect(copy.fraction, 0.25);
    }
  });
}
