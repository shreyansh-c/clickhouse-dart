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

  test('IPv4 literal', () async {
    final rows = await conn.query("SELECT toIPv4('1.2.3.4') AS ip");
    expect(await rows.next(), isTrue);
    expect(rows.valueAt(0), equals('1.2.3.4'));
    await rows.close();
  });

  test('IPv4 round-trip via table', () async {
    await withTable(
      conn,
      'test_ipv4',
      'CREATE TABLE test_ipv4 (ip IPv4) ENGINE = Memory',
      () async {
        final batch = await conn.prepareBatch('INSERT INTO test_ipv4');
        batch.addRow(['192.168.1.1']);
        batch.addRow(['10.0.0.1']);
        await batch.send();
        final rows = await conn.query('SELECT ip FROM test_ipv4 ORDER BY ip');
        final ips = <String>[];
        while (await rows.next()) {
          ips.add(rows.valueAt(0) as String);
        }
        await rows.close();
        expect(ips, containsAll(['192.168.1.1', '10.0.0.1']));
      },
    );
  });
}
