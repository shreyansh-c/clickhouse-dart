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

  test('Array(String) literal', () async {
    final rows = await conn.query("SELECT ['a', 'b', 'c'] AS arr");
    expect(await rows.next(), isTrue);
    expect(rows.valueAt(0), equals(['a', 'b', 'c']));
    await rows.close();
  });

  test('Array(UInt32) literal', () async {
    final rows = await conn.query('SELECT [1, 2, 3] AS arr');
    expect(await rows.next(), isTrue);
    expect(rows.valueAt(0), equals([1, 2, 3]));
    await rows.close();
  });

  test('nested Array(Array(Int32))', () async {
    final rows = await conn.query('SELECT [[1, 2], [3, 4, 5]] AS arr');
    expect(await rows.next(), isTrue);
    final arr = rows.valueAt(0) as List<dynamic>;
    expect(arr[0], equals([1, 2]));
    expect(arr[1], equals([3, 4, 5]));
    await rows.close();
  });

  test('Array(UInt32) insert + select round-trip', () async {
    await withTable(
      conn,
      'test_array',
      'CREATE TABLE test_array (Col1 Array(UInt32)) '
          'ENGINE MergeTree() ORDER BY tuple()',
      () async {
        final batch = await conn.prepareBatch('INSERT INTO test_array');
        batch.addRow([[1, 2, 3]]);
        batch.addRow([<int>[]]);
        await batch.send();
        final rows = await conn.query('SELECT Col1 FROM test_array');
        final got = <dynamic>[];
        while (await rows.next()) {
          got.add(rows.valueAt(0));
        }
        await rows.close();
        expect(got, containsAll(<dynamic>[
          [1, 2, 3],
          <int>[],
        ]));
      },
    );
  });
}
