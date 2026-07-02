// WITH TOTALS surfaces a separate totals row via rows.totals.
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

  test('WITH TOTALS exposes the totals row', () async {
    await withTable(
      conn,
      'test_totals',
      'CREATE TABLE test_totals (g UInt32, v UInt32) ENGINE = Memory',
      () async {
        await conn.exec(
            'INSERT INTO test_totals VALUES (1, 10), (1, 20), (2, 30)');
        final rows = await conn.query(
            'SELECT g, sum(v) AS s FROM test_totals GROUP BY g WITH TOTALS ORDER BY g');
        final grouped = <List<Object?>>[];
        while (await rows.next()) {
          grouped.add([rows.valueAt(0), rows.valueAt(1)]);
        }
        final totals = rows.totals;
        await rows.close();
        expect(grouped.length, equals(2));
        // The totals row sums all values: 10 + 20 + 30 = 60.
        expect(totals, isNotNull);
        expect(totals!['s'], equals(60));
      },
    );
  });
}
