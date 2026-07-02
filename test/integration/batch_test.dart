// prepareBatch → addRow → send, via both a direct connection and a pool.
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

  test('batch insert then select', () async {
    await withTable(
      conn,
      'test_batch',
      'CREATE TABLE test_batch (id UInt32, name String, score Float64) '
          'ENGINE = Memory',
      () async {
        final batch = await conn.prepareBatch('INSERT INTO test_batch');
        batch.addRow([1, 'alice', 9.5]);
        batch.addRow([2, 'bob', 7.0]);
        batch.addRow([3, 'carol', 8.25]);
        await batch.send();

        final rows = await conn
            .query('SELECT id, name, score FROM test_batch ORDER BY id');
        final got = <List<dynamic>>[];
        while (await rows.next()) {
          got.add([rows.valueAt(0), rows.valueAt(1), rows.valueAt(2)]);
        }
        await rows.close();
        expect(got.length, equals(3));
        expect(got[0][0], equals(1));
        expect(got[0][1], equals('alice'));
        expect(got[2][1], equals('carol'));
      },
    );
  });

  test('batch insert via pool', () async {
    final pool = getNativePool(maxOpen: 3);
    try {
      await pool.exec('DROP TABLE IF EXISTS test_pool_batch');
      await pool.exec(
          'CREATE TABLE test_pool_batch (id UInt32, val String) ENGINE = Memory');
      final batch = await pool.prepareBatch('INSERT INTO test_pool_batch');
      batch.addRow([10, 'x']);
      batch.addRow([20, 'y']);
      await batch.send();

      final rows =
          await pool.query('SELECT id, val FROM test_pool_batch ORDER BY id');
      final ids = <int>[];
      while (await rows.next()) {
        ids.add(rows.valueAt(0) as int);
      }
      await rows.close();
      expect(ids, equals([10, 20]));
      await pool.exec('DROP TABLE IF EXISTS test_pool_batch');
    } finally {
      await pool.close();
    }
  });
}
