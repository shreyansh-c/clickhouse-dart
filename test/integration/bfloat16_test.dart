// BFloat16 is ClickHouse 24.11+; skips gracefully on older servers.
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

  test('BFloat16 round-trip within bf16 precision', () async {
    try {
      await conn.exec('DROP TABLE IF EXISTS test_bf16');
      await conn.exec('CREATE TABLE test_bf16 (v BFloat16) ENGINE = Memory');
      final batch = await conn.prepareBatch('INSERT INTO test_bf16');
      batch.addRow([1.5]);
      batch.addRow([-2.5]);
      await batch.send();
      final rows = await conn.query('SELECT v FROM test_bf16 ORDER BY v');
      final got = <double>[];
      while (await rows.next()) {
        got.add((rows.valueAt(0) as num).toDouble());
      }
      await rows.close();
      await conn.exec('DROP TABLE IF EXISTS test_bf16');
      expect(got[0], closeTo(-2.5, 0.05));
      expect(got[1], closeTo(1.5, 0.05));
    } on ClickHouseException catch (e) {
      await conn.exec('DROP TABLE IF EXISTS test_bf16').catchError((_) {});
      markTestSkipped('BFloat16 unsupported on this server: ${e.message}');
    }
  });
}
