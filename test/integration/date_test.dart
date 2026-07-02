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

  test('Date literal decodes correct Y/M/D', () async {
    final rows = await conn.query("SELECT toDate('2023-06-15') AS d");
    await rows.next();
    final d = rows.valueAt(0) as DateTime;
    await rows.close();
    expect([d.year, d.month, d.day], equals([2023, 6, 15]));
  });

  test('Date round-trip via table', () async {
    await withTable(
      conn,
      'test_date',
      'CREATE TABLE test_date (d Date) ENGINE = Memory',
      () async {
        final batch = await conn.prepareBatch('INSERT INTO test_date');
        batch.addRow([DateTime.utc(2020, 2, 29)]);
        await batch.send();
        final rows = await conn.query('SELECT d FROM test_date');
        await rows.next();
        final d = rows.valueAt(0) as DateTime;
        await rows.close();
        expect([d.year, d.month, d.day], equals([2020, 2, 29]));
      },
    );
  });
}
