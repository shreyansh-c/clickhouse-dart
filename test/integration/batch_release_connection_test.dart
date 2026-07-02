// WithReleaseConnection releases the pool connection right after the schema is
// fetched; send() re-acquires one. WithCloseOnFlush finalizes on flush().
import 'package:clickhouse_dart/clickhouse_dart.dart';
import 'package:test/test.dart';

import '_support/test_env.dart';

void main() {
  setUpAll(() async => requireServer());

  Future<void> withPoolTable(
    ClickHousePool pool,
    String name,
    Future<void> Function() body,
  ) async {
    await pool.exec('DROP TABLE IF EXISTS $name');
    await pool.exec('CREATE TABLE $name (id UInt32) ENGINE = Memory');
    try {
      await body();
    } finally {
      await pool.exec('DROP TABLE IF EXISTS $name').catchError((_) {});
    }
  }

  test('releaseConnection frees the pool slot before send()', () async {
    final pool = getNativePool(maxOpen: 2);
    try {
      await withPoolTable(pool, 'test_batch_release', () async {
        final batch = await pool.prepareBatch(
          'INSERT INTO test_batch_release',
          releaseConnection: true,
        );
        // The connection used to fetch the schema is already back in the pool,
        // so it is idle even though the batch object is still open.
        expect(pool.stats.idle, greaterThanOrEqualTo(1));

        batch.addRow([1]);
        batch.addRow([2]);
        batch.addRow([3]);
        await batch.send(); // re-acquires, sends, releases

        final rows = await pool.query('SELECT count() FROM test_batch_release');
        await rows.next();
        final count = rows.valueAt(0);
        await rows.close();
        expect(count, equals(3));
      });
    } finally {
      await pool.close();
    }
  });

  test('closeOnFlush finalizes the INSERT on flush()', () async {
    final pool = getNativePool(maxOpen: 2);
    try {
      await withPoolTable(pool, 'test_batch_cof', () async {
        final batch = await pool.prepareBatch(
          'INSERT INTO test_batch_cof',
          closeOnFlush: true,
        );
        batch.addRow([10]);
        batch.addRow([20]);
        await batch.flush(); // sends + terminates + releases
        expect(batch.isSent, isTrue);

        final rows = await pool.query('SELECT count() FROM test_batch_cof');
        await rows.next();
        final count = rows.valueAt(0);
        await rows.close();
        expect(count, equals(2));
      });
    } finally {
      await pool.close();
    }
  });
}
