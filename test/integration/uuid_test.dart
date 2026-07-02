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

  const sample = '61f0c404-5cb3-11e7-907b-a6006ad3dba0';

  test('UUID literal round-trips its canonical string form', () async {
    final rows = await conn.query("SELECT toUUID('$sample') AS u");
    await rows.next();
    final u = rows.valueAt(0) as String;
    await rows.close();
    expect(u, equals(sample));
  });

  test('UUID round-trip via table', () async {
    await withTable(
      conn,
      'test_uuid',
      'CREATE TABLE test_uuid (u UUID) ENGINE = Memory',
      () async {
        final batch = await conn.prepareBatch('INSERT INTO test_uuid');
        batch.addRow([sample]);
        await batch.send();
        final rows = await conn.query('SELECT u FROM test_uuid');
        await rows.next();
        final u = rows.valueAt(0) as String;
        await rows.close();
        expect(u, equals(sample));
      },
    );
  });
}
