// Column-oriented insert via batch.column(i).appendRow.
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

  test('columnar append via batch.column(i)', () async {
    await withTable(
      conn,
      'test_columnar',
      'CREATE TABLE test_columnar (id UInt32, name String) ENGINE = Memory',
      () async {
        final batch = await conn.prepareBatch('INSERT INTO test_columnar');
        batch.column(0).appendRow(1);
        batch.column(1).appendRow('alice');
        batch.column(0).appendRow(2);
        batch.column(1).appendRow('bob');
        await batch.send();

        final rows =
            await conn.query('SELECT id, name FROM test_columnar ORDER BY id');
        final got = <List<Object?>>[];
        while (await rows.next()) {
          got.add([rows.valueAt(0), rows.valueAt(1)]);
        }
        await rows.close();
        expect(got, equals([
          [1, 'alice'],
          [2, 'bob'],
        ]));
      },
    );
  });
}
