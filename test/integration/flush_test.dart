// flush() emits buffered rows mid-stream without terminating the INSERT.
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

  test('flush emits buffered rows, then send finalizes the rest', () async {
    await withTable(
      conn,
      'test_flush',
      'CREATE TABLE test_flush (id UInt32) ENGINE = Memory',
      () async {
        final batch = await conn.prepareBatch('INSERT INTO test_flush');
        for (int i = 0; i < 50; i++) {
          batch.addRow([i]);
        }
        await batch.flush();
        for (int i = 50; i < 100; i++) {
          batch.addRow([i]);
        }
        await batch.send();

        final rows = await conn.query('SELECT count() FROM test_flush');
        await rows.next();
        final count = rows.valueAt(0);
        await rows.close();
        expect(count, equals(100));
      },
    );
  });
}
