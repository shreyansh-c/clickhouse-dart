// Unit round-trip coverage for Date / Date32 / DateTime / DateTime64.
import 'package:test/test.dart';

import 'round_trip.dart';

void main() {
  group('Date / Date32', () {
    test('Date round-trips a day (UTC midnight)', () async {
      final d = DateTime.utc(2021, 6, 15);
      final c = await roundTripColumn('Date', [d, null]);
      expect(c.valueAt(0), isA<DateTime>());
      expect((c.valueAt(0) as DateTime).isAtSameMomentAs(d), isTrue);
      // null → epoch (1970-01-01)
      expect((c.valueAt(1) as DateTime).isAtSameMomentAs(DateTime.utc(1970, 1, 1)),
          isTrue);
    });

    test('Date32 supports pre-1970 dates', () async {
      final d = DateTime.utc(1969, 6, 15);
      final c = await roundTripColumn('Date32', [d]);
      expect((c.valueAt(0) as DateTime).isAtSameMomentAs(d), isTrue);
    });
  });

  group('DateTime', () {
    test('round-trips a second-precision instant', () async {
      final dt = DateTime.utc(2021, 1, 2, 3, 4, 5);
      final c = await roundTripColumn('DateTime', [dt]);
      expect((c.valueAt(0) as DateTime).isAtSameMomentAs(dt), isTrue);
    });

    test('accepts int epoch and ISO string inputs', () async {
      // int is treated as raw epoch seconds; String is parsed.
      final c = await roundTripColumn(
          'DateTime', [1609556645, '2021-01-02T03:04:05Z']);
      final want = DateTime.utc(2021, 1, 2, 3, 4, 5);
      expect((c.valueAt(0) as DateTime).isAtSameMomentAs(want), isTrue);
      expect((c.valueAt(1) as DateTime).isAtSameMomentAs(want), isTrue);
    });

    test('null → epoch 0', () async {
      final c = await roundTripColumn('DateTime', [null]);
      expect((c.valueAt(0) as DateTime).millisecondsSinceEpoch, equals(0));
    });
  });

  group('DateTime64', () {
    test('preserves millisecond precision (scale 3)', () async {
      final dt = DateTime.utc(2021, 1, 2, 3, 4, 5, 123);
      final c = await roundTripColumn("DateTime64(3, 'UTC')", [dt]);
      expect((c.valueAt(0) as DateTime).isAtSameMomentAs(dt), isTrue);
    });

    test('preserves microsecond precision (scale 6)', () async {
      final dt = DateTime.utc(2021, 1, 2, 3, 4, 5, 123, 456);
      final c = await roundTripColumn("DateTime64(6, 'UTC')", [dt]);
      expect((c.valueAt(0) as DateTime).isAtSameMomentAs(dt), isTrue);
    });

    test('int input is raw ticks at column precision', () async {
      // scale 3 → ticks are milliseconds; 1500 ticks = 1.5s past epoch.
      final c = await roundTripColumn("DateTime64(3, 'UTC')", [1500]);
      expect((c.valueAt(0) as DateTime).millisecondsSinceEpoch, equals(1500));
    });
  });
}
