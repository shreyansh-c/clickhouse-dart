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

  test('unnamed Tuple(String, UInt32) literal', () async {
    final rows = await conn.query("SELECT ('hello', 42) AS t");
    expect(await rows.next(), isTrue);
    final t = rows.valueAt(0) as List<dynamic>;
    expect(t[0], equals('hello'));
    expect(t[1], equals(42));
    await rows.close();
  });

  test('Tuple insert + select round-trip', () async {
    await withTable(
      conn,
      'test_tuple',
      'CREATE TABLE test_tuple (Col1 Tuple(String, Int64)) '
          'ENGINE MergeTree() ORDER BY tuple()',
      () async {
        final batch = await conn.prepareBatch('INSERT INTO test_tuple');
        batch.addRow([['a', 1]]);
        await batch.send();
        final rows = await conn.query('SELECT Col1 FROM test_tuple');
        expect(await rows.next(), isTrue);
        final t = rows.valueAt(0) as List<dynamic>;
        expect(t[0], equals('a'));
        expect(t[1], equals(1));
        await rows.close();
      },
    );
  });
}
