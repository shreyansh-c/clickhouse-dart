// unit round-trip.
import 'package:test/test.dart';

import 'round_trip.dart';

void main() {
  test('Time round-trips a Duration (seconds-in-day)', () async {
    final dec = await roundTripColumn('Time', [
      const Duration(hours: 12, minutes: 34, seconds: 56),
      const Duration(hours: 1),
    ]);
    expect(dec.rowCount, equals(2));
    final d0 = dec.valueAt(0) as Duration;
    expect(d0.inHours, equals(12));
    expect(d0.inMinutes % 60, equals(34));
    expect(d0.inSeconds % 60, equals(56));
    expect((dec.valueAt(1) as Duration).inHours, equals(1));
  });
}
