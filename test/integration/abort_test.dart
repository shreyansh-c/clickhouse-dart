// Aborting a batch discards buffered rows and cleanly terminates the INSERT,
// leaving the connection reusable (see deflection fix, task #22).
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

  test('abort inserts nothing and keeps the connection usable', () async {
    await withTable(
      conn,
      'test_abort',
      'CREATE TABLE test_abort (id UInt32) ENGINE = Memory',
      () async {
        final batch = await conn.prepareBatch('INSERT INTO test_abort');
        batch.addRow([1]);
        batch.addRow([2]);
        await batch.abort();
        expect(batch.isSent, isTrue); // finalized

        // The SAME connection is still usable after abort (deflection fixed).
        final rows = await conn.query('SELECT count() FROM test_abort');
        await rows.next();
        final count = rows.valueAt(0);
        await rows.close();
        expect(count, equals(0));
      },
    );
  });

  test('reusing an aborted batch throws', () async {
    await withTable(
      conn,
      'test_abort2',
      'CREATE TABLE test_abort2 (id UInt32) ENGINE = Memory',
      () async {
        final batch = await conn.prepareBatch('INSERT INTO test_abort2');
        await batch.abort();
        expect(() => batch.addRow([1]), throwsStateError);
        expect(() => batch.send(), throwsStateError);
      },
    );
  });

  test('a fresh batch works after a prior abort on the same connection',
      () async {
    await withTable(
      conn,
      'test_abort3',
      'CREATE TABLE test_abort3 (id UInt32) ENGINE = Memory',
      () async {
        final aborted = await conn.prepareBatch('INSERT INTO test_abort3');
        aborted.addRow([99]);
        await aborted.abort();

        final ok = await conn.prepareBatch('INSERT INTO test_abort3');
        ok.addRow([1]);
        ok.addRow([2]);
        await ok.send();

        final rows = await conn.query('SELECT count() FROM test_abort3');
        await rows.next();
        final count = rows.valueAt(0);
        await rows.close();
        expect(count, equals(2));
      },
    );
  });
}
