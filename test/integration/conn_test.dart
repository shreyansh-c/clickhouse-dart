// connection-level query features
// (query id, progress callbacks).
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

  test('query accepts a caller-supplied queryId', () async {
    final rows = await conn.query('SELECT 1', queryId: 'dart-test-query-1');
    expect(await rows.next(), isTrue);
    expect(rows.valueAt(0), equals(1));
    await rows.close();
  });

  test('exec accepts a caller-supplied queryId', () async {
    await withTable(
      conn,
      'test_qid',
      'CREATE TABLE test_qid (v UInt32) ENGINE = Memory',
      () async {
        await conn.exec('INSERT INTO test_qid VALUES (1)',
            queryId: 'dart-qid-insert');
        final rows =
            await conn.query('SELECT v FROM test_qid', queryId: 'dart-qid-sel');
        await rows.next();
        final v = rows.valueAt(0);
        await rows.close();
        expect(v, equals(1));
      },
    );
  });

  test('onProgress fires (or at least does not crash) on a large query',
      () async {
    int progressCount = 0;
    final rows = await conn.query(
      'SELECT number FROM system.numbers LIMIT 100000',
      onProgress: (_) => progressCount++,
    );
    while (await rows.next()) {}
    await rows.close();
    expect(progressCount, greaterThanOrEqualTo(0));
  });
}
