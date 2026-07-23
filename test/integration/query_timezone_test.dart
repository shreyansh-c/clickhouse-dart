// A3: per-query timezone override (mirrors clickhouse-go's WithUserLocation).
//
// `query(..., timezone: 'IANA/Zone')` changes how DateTime / DateTime64 columns
// in the result are decoded: the returned DateTime is UTC-flagged but its
// wall-clock fields are shifted to the requested zone. The underlying instant is
// unchanged; only the presentation timezone differs — so two reads of the same
// stored value under different zones differ by exactly the zone offset.
import 'package:clickhouse/clickhouse.dart';
import 'package:test/test.dart';

import '_support/test_env.dart';

void main() {
  late ClickHouseConnection conn;

  setUpAll(() async {
    await requireServer();
    conn = await getNativeConnection();
  });
  tearDownAll(() async => conn.close());

  // A fixed instant with no DST ambiguity in the zones under test.
  const epoch = 1609459200; // 2021-01-01 00:00:00 UTC

  Future<DateTime> readDt(String sql, {String? timezone}) async {
    final row = await conn.queryRow(sql, timezone: timezone);
    return row!['dt'] as DateTime;
  }

  group('per-query timezone (A3)', () {
    test('shifts a DateTime column to the requested zone', () async {
      final utc = await readDt('SELECT toDateTime($epoch) AS dt',
          timezone: 'UTC');
      final kolkata = await readDt('SELECT toDateTime($epoch) AS dt',
          timezone: 'Asia/Kolkata');

      // UTC read reproduces the exact instant.
      expect(utc, equals(DateTime.utc(2021, 1, 1, 0, 0, 0)));
      // Asia/Kolkata is a fixed +05:30 offset (no DST): the wall clock advances.
      expect(kolkata.difference(utc),
          equals(const Duration(hours: 5, minutes: 30)));
    });

    test('a negative-offset zone shifts the wall clock backwards', () async {
      final utc =
          await readDt('SELECT toDateTime($epoch) AS dt', timezone: 'UTC');
      // Etc/GMT+5 is a fixed -05:00 offset (POSIX sign convention).
      final gmtMinus5 =
          await readDt('SELECT toDateTime($epoch) AS dt', timezone: 'Etc/GMT+5');
      expect(gmtMinus5.difference(utc), equals(const Duration(hours: -5)));
    });

    test('applies to DateTime64 columns too', () async {
      final utc = await readDt(
          "SELECT toDateTime64('2021-01-01 00:00:00.500', 3, 'UTC') AS dt",
          timezone: 'UTC');
      final kolkata = await readDt(
          "SELECT toDateTime64('2021-01-01 00:00:00.500', 3, 'UTC') AS dt",
          timezone: 'Asia/Kolkata');
      expect(kolkata.difference(utc),
          equals(const Duration(hours: 5, minutes: 30)));
      // Sub-second precision is preserved through the shift.
      expect(utc.millisecond, equals(500));
      expect(kolkata.millisecond, equals(500));
    });

    test('no timezone override falls back to the server session zone',
        () async {
      // Without an override the server session tz (UTC in the test container)
      // is used — the same as an explicit UTC override here.
      final implicit = await readDt('SELECT toDateTime($epoch) AS dt');
      final explicit =
          await readDt('SELECT toDateTime($epoch) AS dt', timezone: 'UTC');
      expect(implicit, equals(explicit));
    });

    test('the override is per-call: a later query is unaffected', () async {
      await readDt('SELECT toDateTime($epoch) AS dt', timezone: 'Asia/Kolkata');
      // A subsequent query with no override must not inherit the previous zone.
      final after = await readDt('SELECT toDateTime($epoch) AS dt');
      expect(after, equals(DateTime.utc(2021, 1, 1, 0, 0, 0)));
    });

    test('selectAll honours the timezone override', () async {
      final rows = await conn.selectAll(
        'SELECT toDateTime($epoch) AS dt',
        (r) => r['dt'] as DateTime,
        timezone: 'Asia/Kolkata',
      );
      expect(rows.single,
          equals(DateTime.utc(2021, 1, 1, 5, 30, 0)));
    });
  });
}
