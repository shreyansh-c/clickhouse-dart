import 'package:clickhouse_dart/clickhouse_dart.dart';
import 'package:test/test.dart';

import '_support/test_env.dart';

void main() {
  late ClickHouseConnection conn;

  setUpAll(() async {
    await requireServer();
    conn = await getNativeConnection();
  });
  tearDownAll(() async => conn.close());

  test('DateTime round-trip (UTC)', () async {
    await withTable(
      conn,
      'test_datetime',
      "CREATE TABLE test_datetime (t DateTime('UTC')) ENGINE = Memory",
      () async {
        final batch = await conn.prepareBatch('INSERT INTO test_datetime');
        batch.addRow([DateTime.utc(2023, 6, 15, 12, 34, 56)]);
        await batch.send();
        final rows = await conn.query('SELECT t FROM test_datetime');
        await rows.next();
        final t = rows.valueAt(0) as DateTime;
        await rows.close();
        expect(t.toUtc(), equals(DateTime.utc(2023, 6, 15, 12, 34, 56)));
      },
    );
  });

  test('DateTime literal decodes correct wall clock', () async {
    final rows =
        await conn.query("SELECT toDateTime('2021-01-02 03:04:05', 'UTC') AS t");
    await rows.next();
    final t = (rows.valueAt(0) as DateTime).toUtc();
    await rows.close();
    expect([t.year, t.month, t.day, t.hour, t.minute, t.second],
        equals([2021, 1, 2, 3, 4, 5]));
  });

  test('DateTime with a named timezone applies the offset', () async {
    // Take the instant 2021-06-01 00:00:00 UTC and view it in Tokyo (UTC+9).
    // The Tokyo-typed column must render the wall clock as 09:00.
    final rows = await conn.query(
        "SELECT toTimeZone(toDateTime('2021-06-01 00:00:00', 'UTC'), 'Asia/Tokyo') AS t");
    await rows.next();
    final t = rows.valueAt(0) as DateTime;
    await rows.close();
    // valueAt returns a UTC-flagged DateTime whose fields are the Tokyo wall clock.
    expect(t.hour, equals(9));
  });
}
