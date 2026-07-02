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

  test('LowCardinality(String) literal', () async {
    final rows = await conn.query("SELECT toLowCardinality('hello') AS lc");
    expect(await rows.next(), isTrue);
    expect(rows.valueAt(0), equals('hello'));
    await rows.close();
  });

  test('LowCardinality(String) dictionary reuse across rows', () async {
    final rows = await conn.query('''
      SELECT toLowCardinality(v)
      FROM (SELECT 1 AS n, 'a' AS v UNION ALL SELECT 2, 'b' UNION ALL SELECT 3, 'a')
      ORDER BY n
    ''');
    final values = <dynamic>[];
    while (await rows.next()) {
      values.add(rows.valueAt(0));
    }
    await rows.close();
    expect(values, equals(['a', 'b', 'a']));
  });

  test('LowCardinality(String) insert + select round-trip', () async {
    await withTable(
      conn,
      'test_lc',
      'CREATE TABLE test_lc (Col1 LowCardinality(String)) '
          'ENGINE MergeTree() ORDER BY tuple()',
      () async {
        final batch = await conn.prepareBatch('INSERT INTO test_lc');
        for (final v in ['x', 'y', 'x', 'z', 'y']) {
          batch.addRow([v]);
        }
        await batch.send();
        final rows =
            await conn.query('SELECT Col1 FROM test_lc ORDER BY Col1');
        final got = <dynamic>[];
        while (await rows.next()) {
          got.add(rows.valueAt(0));
        }
        await rows.close();
        expect(got, equals(['x', 'x', 'y', 'y', 'z']));
      },
    );
  });
}
