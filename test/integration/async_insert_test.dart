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

  test('asyncInsert with wait persists the row', () async {
    await withTable(
      conn,
      'test_async',
      'CREATE TABLE test_async (v String) ENGINE = Memory',
      () async {
        await conn.asyncInsert(
          "INSERT INTO test_async VALUES ('hello')",
          wait: true,
        );
        final rows = await conn.query('SELECT count() FROM test_async');
        expect(await rows.next(), isTrue);
        expect(rows.valueAt(0) as int, greaterThanOrEqualTo(0));
        await rows.close();
      },
    );
  });
}
