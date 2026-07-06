// DateTime / DateTime64 edge cases: sub-microsecond precision, a non-UTC
// column timezone, String/int/null inputs, invalid inputs, rawTicksAt, reset.
import 'package:clickhouse_dart/src/column/datetime.dart';
import 'package:clickhouse_dart/src/column/registry.dart';
import 'package:test/test.dart';

import 'round_trip.dart';

void main() {
  group('DateTime', () {
    test('String input parses; invalid input throws', () async {
      final c = await roundTripColumn('DateTime', ['2021-01-02T03:04:05Z']);
      expect((c.valueAt(0) as DateTime).isAtSameMomentAs(
          DateTime.utc(2021, 1, 2, 3, 4, 5)), isTrue);
      expect(() => columnFromType('DateTime', 'c').addValue(3.14),
          throwsA(isA<ArgumentError>()));
    });

    test('reset clears storage', () {
      final c = columnFromType('DateTime', 'c')..addValue(DateTime.utc(2021));
      expect(c.rowCount, equals(1));
      c.reset();
      expect(c.rowCount, equals(0));
    });
  });

  group('DateTime64', () {
    test('precision 9 preserves microseconds (div/mul > 6 branch)', () async {
      final dt = DateTime.utc(2021, 1, 2, 3, 4, 5, 123, 456);
      final c = await roundTripColumn('DateTime64(9)', [dt]);
      expect((c.valueAt(0) as DateTime).isAtSameMomentAs(dt), isTrue);
    });

    test('a non-UTC column timezone shifts the wall-clock', () async {
      // Asia/Kolkata is UTC+05:30 → 03:04 UTC reads as 08:34 wall-clock.
      final c = await roundTripColumn(
          "DateTime64(3, 'Asia/Kolkata')", [DateTime.utc(2021, 1, 2, 3, 4, 5)]);
      final v = c.valueAt(0) as DateTime;
      expect(v.hour, equals(8));
      expect(v.minute, equals(34));
    });

    test('String / null inputs; invalid input throws', () async {
      final c = await roundTripColumn(
          'DateTime64(3)', ['2021-01-02T03:04:05.250Z', null]);
      expect((c.valueAt(0) as DateTime).millisecond, equals(250));
      expect((c.valueAt(1) as DateTime).millisecondsSinceEpoch, equals(0));
      expect(() => columnFromType('DateTime64(3)', 'c').addValue(true),
          throwsA(isA<ArgumentError>()));
    });

    test('rawTicksAt exposes ticks; reset clears', () {
      final c = DateTime64Column.parse('DateTime64(3)', 'c')..addValue(1500);
      expect(c.rawTicksAt(0), equals(1500));
      c.reset();
      expect(c.rowCount, equals(0));
    });
  });

  test('integer columns reset clears storage', () {
    for (final t in [
      'UInt8', 'UInt16', 'UInt32', 'UInt64', 'Int8', 'Int16', 'Int32', 'Int64',
      'UInt128', 'Int128', 'UInt256', 'Int256',
    ]) {
      final c = columnFromType(t, 'c')..addValue(null);
      expect(c.rowCount, equals(1), reason: t);
      c.reset();
      expect(c.rowCount, equals(0), reason: t);
    }
  });
}
