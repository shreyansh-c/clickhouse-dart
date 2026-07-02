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

  test('a query with no matching rows yields an empty result', () async {
    final rows =
        await conn.query('SELECT number FROM system.numbers WHERE 1 = 0 LIMIT 10');
    expect(await rows.next(), isFalse);
    await rows.close();
  });

  test('SELECT over an empty table returns nothing', () async {
    await withTable(
      conn,
      'test_empty',
      'CREATE TABLE test_empty (id UInt32) ENGINE = Memory',
      () async {
        final rows = await conn.query('SELECT id FROM test_empty');
        expect(await rows.next(), isFalse);
        await rows.close();
      },
    );
  });
}
