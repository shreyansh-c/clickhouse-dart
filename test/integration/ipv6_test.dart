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

  test('IPv6 loopback literal', () async {
    final rows = await conn.query("SELECT toIPv6('::1') AS ip");
    expect(await rows.next(), isTrue);
    expect((rows.valueAt(0) as String), contains('0001'));
    await rows.close();
  });

  test('IPv6 round-trip via table', () async {
    await withTable(
      conn,
      'test_ipv6',
      'CREATE TABLE test_ipv6 (ip IPv6) ENGINE = Memory',
      () async {
        final batch = await conn.prepareBatch('INSERT INTO test_ipv6');
        batch.addRow(['2001:db8::1']);
        await batch.send();
        final rows = await conn.query('SELECT ip FROM test_ipv6');
        // Read fully and close BEFORE asserting, so a failed expectation can
        // never strand an open stream on the shared connection.
        expect(await rows.next(), isTrue);
        final ip = (rows.valueAt(0) as String).toLowerCase();
        await rows.close();
        // Our IPv6 renders the uncompressed form: 2001:0db8:...:0001.
        expect(ip, equals('2001:0db8:0000:0000:0000:0000:0000:0001'));
      },
    );
  });
}
