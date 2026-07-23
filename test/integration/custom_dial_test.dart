// A custom dialer supplies the transport socket instead of the default connect.
import 'dart:io';

import 'package:clickhouse/clickhouse.dart';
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

  // B2: dialStrategy — the richer dialer that receives a DialContext
  // (connection id + resolved address + options), mirroring clickhouse-go's
  // DialStrategy.
  group('dialStrategy (B2)', () {
    test('receives the resolved address, options and a connection id', () async {
      DialContext? seen;
      final opts = ClickHouseOptions(
        host: testHost,
        port: testPort,
        database: testDatabase,
        username: testUser,
        password: testPassword,
        dialStrategy: (ctx) async {
          seen = ctx;
          return Socket.connect(ctx.host, ctx.port);
        },
      );
      final conn = await ClickHouseConnection.connect(opts);
      try {
        expect(await conn.ping(), isTrue);
      } finally {
        await conn.close();
      }
      expect(seen, isNotNull);
      expect(seen!.host, equals(testHost));
      expect(seen!.port, equals(testPort));
      // The full options object is handed through (so a strategy can inspect
      // TLS/auth/etc.).
      expect(seen!.options.username, equals(testUser));
      expect(seen!.connId, isNonNegative);
    });

    test('connId increases across separately dialed connections', () async {
      final ids = <int>[];
      ClickHouseOptions opts() => ClickHouseOptions(
            host: testHost,
            port: testPort,
            database: testDatabase,
            username: testUser,
            password: testPassword,
            dialStrategy: (ctx) async {
              ids.add(ctx.connId);
              return Socket.connect(ctx.host, ctx.port);
            },
          );
      final c1 = await ClickHouseConnection.connect(opts());
      final c2 = await ClickHouseConnection.connect(opts());
      await c1.close();
      await c2.close();
      expect(ids, hasLength(2));
      expect(ids[1], greaterThan(ids[0]));
    });

    test('dialStrategy takes precedence over dial when both are set', () async {
      var strategyUsed = false;
      var plainDialUsed = false;
      final conn = await ClickHouseConnection.connect(ClickHouseOptions(
        host: testHost,
        port: testPort,
        database: testDatabase,
        username: testUser,
        password: testPassword,
        dial: (h, p) async {
          plainDialUsed = true;
          return Socket.connect(h, p);
        },
        dialStrategy: (ctx) async {
          strategyUsed = true;
          return Socket.connect(ctx.host, ctx.port);
        },
      ));
      try {
        expect(await conn.ping(), isTrue);
      } finally {
        await conn.close();
      }
      expect(strategyUsed, isTrue);
      expect(plainDialUsed, isFalse);
    });
  });
}
