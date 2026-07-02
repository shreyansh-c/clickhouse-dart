// Basic scalar column round-trips.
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

  test('string + int constants', () async {
    final rows = await conn.query("SELECT 42 AS n, 'hello' AS s");
    expect(await rows.next(), isTrue);
    expect(rows.valueAt(0), equals(42));
    expect(rows.valueAt(1), equals('hello'));
    await rows.close();
  });

  test('all integer widths round-trip', () async {
    await withTable(
      conn,
      'test_ints',
      'CREATE TABLE test_ints ('
          'a Int8, b Int16, c Int32, d Int64, '
          'e UInt8, f UInt16, g UInt32, h UInt64'
          ') ENGINE MergeTree() ORDER BY tuple()',
      () async {
        final batch = await conn.prepareBatch('INSERT INTO test_ints');
        // UInt64 max exceeds Dart's 63-bit int literal range; see bigint_test
        // for the full-width unsigned edge. Use a representable value here.
        batch.addRow([-128, -32768, -2147483648, -9223372036854775808, 255, 65535, 4294967295, 9223372036854775807]);
        await batch.send();
        final rows = await conn.query(
            'SELECT a, b, c, d, e, f, g, h FROM test_ints');
        expect(await rows.next(), isTrue);
        expect(rows.valueAt(0), equals(-128));
        expect(rows.valueAt(1), equals(-32768));
        expect(rows.valueAt(2), equals(-2147483648));
        expect(rows.valueAt(3), equals(-9223372036854775808));
        expect(rows.valueAt(4), equals(255));
        expect(rows.valueAt(5), equals(65535));
        expect(rows.valueAt(6), equals(4294967295));
        await rows.close();
      },
    );
  });

  test('Float32 / Float64 round-trip', () async {
    await withTable(
      conn,
      'test_floats',
      'CREATE TABLE test_floats (a Float32, b Float64) '
          'ENGINE MergeTree() ORDER BY tuple()',
      () async {
        final batch = await conn.prepareBatch('INSERT INTO test_floats');
        batch.addRow([1.5, 2.25]);
        await batch.send();
        final rows = await conn.query('SELECT a, b FROM test_floats');
        expect(await rows.next(), isTrue);
        expect(rows.valueAt(0), closeTo(1.5, 1e-6));
        expect(rows.valueAt(1), closeTo(2.25, 1e-9));
        await rows.close();
      },
    );
  });

  test('Bool round-trip', () async {
    await withTable(
      conn,
      'test_bool',
      'CREATE TABLE test_bool (a Bool) ENGINE MergeTree() ORDER BY tuple()',
      () async {
        final batch = await conn.prepareBatch('INSERT INTO test_bool');
        batch.addRow([true]);
        batch.addRow([false]);
        await batch.send();
        final rows = await conn.query('SELECT a FROM test_bool ORDER BY a');
        final got = <dynamic>[];
        while (await rows.next()) {
          got.add(rows.valueAt(0));
        }
        await rows.close();
        expect(got, equals([false, true]));
      },
    );
  });

  test('Nullable(String) with null', () async {
    final rows = await conn.query('SELECT CAST(NULL AS Nullable(String)) AS s');
    expect(await rows.next(), isTrue);
    expect(rows.valueAt(0), isNull);
    await rows.close();
  });
}
