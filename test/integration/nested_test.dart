// Nested(...) desugars to Array(Tuple(...)); accessed via dotted sub-columns.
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

  test('Nested(k String, v UInt32) round-trip via dotted columns', () async {
    await withTable(
      conn,
      'test_nested',
      'CREATE TABLE test_nested (id UInt32, tags Nested(k String, v UInt32)) '
          'ENGINE = Memory',
      () async {
        await conn.exec("INSERT INTO test_nested (id, tags.k, tags.v) "
            "VALUES (1, ['a','b'], [10,20])");
        final rows = await conn
            .query('SELECT id, tags.k, tags.v FROM test_nested ORDER BY id');
        await rows.next();
        final id = rows.valueAt(0);
        final k = rows.valueAt(1);
        final v = rows.valueAt(2);
        await rows.close();
        expect(id, equals(1));
        expect(k, equals(['a', 'b']));
        expect(v, equals([10, 20]));
      },
    );
  });
}
