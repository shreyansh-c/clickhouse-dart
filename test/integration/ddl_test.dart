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

  test('CREATE / ALTER / RENAME / DROP lifecycle', () async {
    await conn.exec('DROP TABLE IF EXISTS test_ddl');
    await conn.exec('DROP TABLE IF EXISTS test_ddl_renamed');
    await conn.exec('CREATE TABLE test_ddl (id UInt32) ENGINE = Memory');
    await conn.exec('ALTER TABLE test_ddl ADD COLUMN name String');
    // Verify the added column is visible.
    final rows = await conn.query(
        "SELECT name FROM system.columns WHERE table = 'test_ddl' ORDER BY name");
    final cols = <String>[];
    while (await rows.next()) {
      cols.add(rows.valueAt(0) as String);
    }
    await rows.close();
    expect(cols, containsAll(['id', 'name']));

    await conn.exec('RENAME TABLE test_ddl TO test_ddl_renamed');
    await conn.exec('DROP TABLE IF EXISTS test_ddl_renamed');
  });
}
