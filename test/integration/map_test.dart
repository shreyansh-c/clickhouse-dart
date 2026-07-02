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

  test('Map(String, UInt32) literal', () async {
    final rows = await conn.query("SELECT map('a', 1, 'b', 2) AS m");
    expect(await rows.next(), isTrue);
    final m = rows.valueAt(0) as Map<dynamic, dynamic>;
    expect(m['a'], equals(1));
    expect(m['b'], equals(2));
    await rows.close();
  });

  test('Map(String, String) insert + select round-trip', () async {
    await withTable(
      conn,
      'test_map',
      'CREATE TABLE test_map (Col1 Map(String, String)) '
          'ENGINE MergeTree() ORDER BY tuple()',
      () async {
        final batch = await conn.prepareBatch('INSERT INTO test_map');
        batch.addRow([
          {'k1': 'v1', 'k2': 'v2'}
        ]);
        await batch.send();
        final rows = await conn.query('SELECT Col1 FROM test_map');
        expect(await rows.next(), isTrue);
        final m = rows.valueAt(0) as Map<dynamic, dynamic>;
        expect(m['k1'], equals('v1'));
        expect(m['k2'], equals('v2'));
        await rows.close();
      },
    );
  });
}
