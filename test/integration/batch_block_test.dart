// Appending rows with mixed column types in a single batch block.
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

  test('batch appends rows across mixed column types', () async {
    await withTable(
      conn,
      'test_batch_block',
      'CREATE TABLE test_batch_block ('
          'n1 Int32, '
          'n2 LowCardinality(String), '
          'n3 Tuple(String, Int32), '
          'n4 DateTime(\'UTC\')'
          ') ENGINE = Memory',
      () async {
        final batch = await conn.prepareBatch('INSERT INTO test_batch_block');
        for (int i = 0; i < 10; i++) {
          batch.addRow([
            i,
            'lc$i',
            ['t$i', i * 2],
            DateTime.utc(2023, 1, 1).add(Duration(hours: i)),
          ]);
        }
        await batch.send();

        final rows =
            await conn.query('SELECT count(), max(n1) FROM test_batch_block');
        await rows.next();
        final count = rows.valueAt(0);
        final maxN1 = rows.valueAt(1);
        await rows.close();
        expect(count, equals(10));
        expect(maxN1, equals(9));
      },
    );
  });
}
