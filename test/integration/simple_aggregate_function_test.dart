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

  test('SimpleAggregateFunction(max, Int64) column', () async {
    await withTable(
      conn,
      'test_saf',
      'CREATE TABLE test_saf '
          '(id UInt32, val SimpleAggregateFunction(max, Int64)) '
          'ENGINE = AggregatingMergeTree() ORDER BY id',
      () async {
        await conn.exec('INSERT INTO test_saf VALUES (1, 100), (2, 200)');
        final rows = await conn.query('SELECT id, val FROM test_saf ORDER BY id');
        final results = <List<dynamic>>[];
        while (await rows.next()) {
          results.add([rows.valueAt(0), rows.valueAt(1)]);
        }
        await rows.close();
        expect(results[0][1], equals(100));
        expect(results[1][1], equals(200));
      },
    );
  });
}
