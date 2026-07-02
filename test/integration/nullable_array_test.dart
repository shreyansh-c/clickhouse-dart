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

  test('Nullable(String) with null and non-null values', () async {
    await withTable(
      conn,
      'test_nullable',
      'CREATE TABLE test_nullable (id UInt32, s Nullable(String)) ENGINE = Memory',
      () async {
        final batch = await conn.prepareBatch('INSERT INTO test_nullable');
        batch.addRow([1, 'hello']);
        batch.addRow([2, null]);
        await batch.send();
        final rows =
            await conn.query('SELECT id, s FROM test_nullable ORDER BY id');
        final got = <List<Object?>>[];
        while (await rows.next()) {
          got.add([rows.valueAt(0), rows.valueAt(1)]);
        }
        await rows.close();
        expect(got[0], equals([1, 'hello']));
        expect(got[1], equals([2, null]));
      },
    );
  });

  test('Array(Nullable(UInt32)) preserves nulls inside the array', () async {
    await withTable(
      conn,
      'test_arr_nullable',
      'CREATE TABLE test_arr_nullable (a Array(Nullable(UInt32))) ENGINE = Memory',
      () async {
        await conn.exec('INSERT INTO test_arr_nullable VALUES ([1, NULL, 3])');
        final rows = await conn.query('SELECT a FROM test_arr_nullable');
        await rows.next();
        final a = rows.valueAt(0) as List;
        await rows.close();
        expect(a, equals([1, null, 3]));
      },
    );
  });
}
