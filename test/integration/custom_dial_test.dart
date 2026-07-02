// A custom dialer supplies the transport socket instead of the default connect.
import 'dart:io';

import 'package:clickhouse_dart/clickhouse_dart.dart';
import 'package:test/test.dart';

import '_support/test_env.dart';

void main() {
  setUpAll(() async => requireServer());

  test('custom dialer is invoked and the connection works through it',
      () async {
    var dialCalls = 0;
    String? dialedHost;
    final conn = await ClickHouseConnection.connect(ClickHouseOptions(
      host: testHost,
      port: testPort,
      database: testDatabase,
      username: testUser,
      password: testPassword,
      dial: (host, port) async {
        dialCalls++;
        dialedHost = host;
        return Socket.connect(host, port);
      },
    ));
    try {
      final rows = await conn.query('SELECT 1');
      await rows.next();
      final v = rows.valueAt(0);
      await rows.close();
      expect(v, equals(1));
    } finally {
      await conn.close();
    }
    expect(dialCalls, equals(1));
    expect(dialedHost, equals(testHost));
  });

  test('dialer can redirect the target address', () async {
    // Options point at a bogus host; the dialer ignores it and connects to the
    // real server — proving the dialer fully owns address resolution.
    final conn = await ClickHouseConnection.connect(ClickHouseOptions(
      host: 'nonexistent.invalid',
      port: 1,
      database: testDatabase,
      username: testUser,
      password: testPassword,
      dial: (_, _) => Socket.connect(testHost, testPort),
    ));
    try {
      expect(await conn.ping(), isTrue);
    } finally {
      await conn.close();
    }
  });
}
