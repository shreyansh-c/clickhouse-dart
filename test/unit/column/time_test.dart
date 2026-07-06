// Unit round-trip coverage for Time (seconds) and Time64 (all precisions,
// including the generic <6 and >6 fallback branches).
import 'package:test/test.dart';

import 'round_trip.dart';

void main() {
  group('Time', () {
    test('round-trips a Duration (seconds-in-day)', () async {
      final dec = await roundTripColumn('Time', [
        const Duration(hours: 12, minutes: 34, seconds: 56),
        const Duration(hours: 1),
      ]);
      final d0 = dec.valueAt(0) as Duration;
      expect(d0.inSeconds, equals(12 * 3600 + 34 * 60 + 56));
      expect((dec.valueAt(1) as Duration).inHours, equals(1));
    });

    test('accepts int (raw seconds) and null → 0', () async {
      final dec = await roundTripColumn('Time', [3661, null]);
      expect((dec.valueAt(0) as Duration).inSeconds, equals(3661));
      expect((dec.valueAt(1) as Duration).inSeconds, equals(0));
    });

    test('rejects a non-Duration/int value', () async {
      await expectLater(roundTripColumn('Time', ['nope']),
          throwsA(isA<ArgumentError>()));
    });
  });

  group('Time64', () {
    test('precision 0 (seconds)', () async {
      final dec = await roundTripColumn('Time64(0)', [const Duration(seconds: 5)]);
      expect((dec.valueAt(0) as Duration).inSeconds, equals(5));
    });

    test('precision 3 (milliseconds), incl. tz in type', () async {
      final dec = await roundTripColumn(
          "Time64(3, 'UTC')", [const Duration(milliseconds: 1234)]);
      expect((dec.valueAt(0) as Duration).inMilliseconds, equals(1234));
    });

    test('precision 6 (microseconds)', () async {
      final dec = await roundTripColumn(
          'Time64(6)', [const Duration(microseconds: 987654)]);
      expect((dec.valueAt(0) as Duration).inMicroseconds, equals(987654));
    });

    test('precision 9 (nanoseconds) truncates to microseconds', () async {
      final dec = await roundTripColumn(
          'Time64(9)', [const Duration(microseconds: 500)]);
      expect((dec.valueAt(0) as Duration).inMicroseconds, equals(500));
    });

    test('generic precision <6 (deciseconds, p=1)', () async {
      final dec = await roundTripColumn(
          'Time64(1)', [const Duration(milliseconds: 1200)]);
      expect((dec.valueAt(0) as Duration).inMilliseconds, equals(1200));
    });

    test('generic precision >6 (p=7)', () async {
      final dec = await roundTripColumn(
          'Time64(7)', [const Duration(microseconds: 42)]);
      expect((dec.valueAt(0) as Duration).inMicroseconds, equals(42));
    });

    test('accepts int ticks and null → 0', () async {
      final dec = await roundTripColumn('Time64(3)', [1500, null]);
      expect((dec.valueAt(0) as Duration).inMilliseconds, equals(1500));
      expect((dec.valueAt(1) as Duration).inMilliseconds, equals(0));
    });

    test('rejects a non-Duration/int value', () async {
      await expectLater(roundTripColumn('Time64(3)', [3.14]),
          throwsA(isA<ArgumentError>()));
    });
  });
}
