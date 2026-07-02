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

  test('DateTime64(3) millisecond round-trip', () async {
    await withTable(
      conn,
      'test_dt64',
      "CREATE TABLE test_dt64 (t DateTime64(3, 'UTC')) ENGINE = Memory",
      () async {
        final v = DateTime.utc(2023, 6, 15, 12, 34, 56, 789);
        final batch = await conn.prepareBatch('INSERT INTO test_dt64');
        batch.addRow([v]);
        await batch.send();
        final rows = await conn.query('SELECT t FROM test_dt64');
        await rows.next();
        final t = (rows.valueAt(0) as DateTime).toUtc();
        await rows.close();
        expect(t, equals(v));
      },
    );
  });

  test('DateTime64(6) microsecond round-trip', () async {
    await withTable(
      conn,
      'test_dt64_6',
      "CREATE TABLE test_dt64_6 (t DateTime64(6, 'UTC')) ENGINE = Memory",
      () async {
        final v = DateTime.utc(2023, 1, 1, 0, 0, 0, 0, 123456);
        final batch = await conn.prepareBatch('INSERT INTO test_dt64_6');
        batch.addRow([v]);
        await batch.send();
        final rows = await conn.query('SELECT t FROM test_dt64_6');
        await rows.next();
        final t = (rows.valueAt(0) as DateTime).toUtc();
        await rows.close();
        expect(t.microsecondsSinceEpoch, equals(v.microsecondsSinceEpoch));
      },
    );
  });
}
