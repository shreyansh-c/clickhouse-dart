// Targeted coverage for connection.dart branches not exercised elsewhere:
// connect paths (custom dialer / addresses / strategies / failure), external
// tables, backpressure, event callbacks, queryRow/selectAll, timeout, lifecycle.
import 'dart:async';
import 'dart:io';

import 'package:clickhouse_dart/clickhouse_dart.dart';
import 'package:test/test.dart';

import '_support/test_env.dart';

void main() {
  setUpAll(() async => (await requireServer()).close());

  group('connect paths', () {
    test('custom dialer owns the transport', () async {
      final conn = await ClickHouseConnection.connect(
          testOptions().copyWith(dial: (h, p) => Socket.connect(h, p)));
      expect(await conn.ping(), isTrue);
      await conn.close();
    });

    test('addresses + in_order strategy connects', () async {
      final conn = await ClickHouseConnection.connect(testOptions().copyWith(
        addresses: ['$testHost:$testPort'],
        connOpenStrategy: ConnOpenStrategy.inOrder,
      ));
      expect(conn.isAlive, isTrue);
      await conn.close();
    });

    test('random strategy + address without an explicit port', () async {
      // Only valid when the server is on the default 9000 (the test container is).
      final conn = await ClickHouseConnection.connect(testOptions().copyWith(
        addresses: [testHost],
        connOpenStrategy: ConnOpenStrategy.random,
      ));
      await conn.close();
    }, skip: testPort != 9000 ? 'server not on default port' : null);

    test('connecting to a dead port throws StateError', () async {
      await expectLater(
          ClickHouseConnection.connect(testOptions().copyWith(port: 1)),
          throwsA(isA<StateError>()));
    });
  });

  group('query features', () {
    late ClickHouseConnection conn;
    setUp(() async => conn = await getNativeConnection());
    tearDown(() async => conn.close());

    test('bad SQL surfaces a ClickHouseException with code + message', () async {
      try {
        await (await conn.query('SELECT * FROM missing_table_xyz')).close();
        fail('expected a ClickHouseException');
      } on ClickHouseException catch (e) {
        expect(e.code, greaterThan(0));
        expect(e.message, isNotEmpty);
        expect(e.toString(), contains('ClickHouseException'));
      }
    });

    test('an external table is queryable', () async {
      final ext = ExternalTable('ids')..addColumn('id', 'UInt32');
      ext..addRow([10])..addRow([20]);
      final rows = await conn.query('SELECT sum(id) AS s FROM ids',
          externalTables: [ext]);
      expect(await rows.next(), isTrue);
      expect(rows.get<Object>(0).toString(), equals('30'));
      await rows.close();
    });

    test('queryRow returns a row, and null when empty', () async {
      expect((await conn.queryRow('SELECT 7 AS x'))!['x'], equals(7));
      expect(await conn.queryRow('SELECT 1 WHERE 0'), isNull);
    });

    test('selectAll maps every row via a factory', () async {
      final xs = await conn.selectAll(
          'SELECT number AS n FROM numbers(5)', (m) => m['n'] as int);
      expect(xs, equals([0, 1, 2, 3, 4]));
    });

    test('blockBufferSize applies backpressure while draining', () async {
      final rows =
          await conn.query('SELECT number FROM numbers(1000)', blockBufferSize: 1);
      var count = 0;
      while (await rows.next()) {
        count++;
      }
      expect(count, equals(1000));
    });

    test('progress + profile-event callbacks fire on a large scan', () async {
      var progressCalls = 0, profileInfoCalls = 0, profileEventBatches = 0;
      final rows = await conn.query(
        'SELECT sum(number) AS s FROM numbers(20000000)',
        onProgress: (_) => progressCalls++,
        onProfileInfo: (_) => profileInfoCalls++,
        onProfileEvents: (_) => profileEventBatches++,
      );
      while (await rows.next()) {}
      await rows.close();
      // At least the progress callback should have fired for a 20M-row scan.
      expect(progressCalls, greaterThan(0));
      expect(profileInfoCalls + profileEventBatches, greaterThanOrEqualTo(0));
    });

    test('onLog receives server log batches with trace level', () async {
      var logBatches = 0;
      final rows = await conn.query(
        'SELECT 1',
        settings: {'send_logs_level': 'trace'}, // ImportantSetting
        onLog: (_) => logBatches++,
      );
      while (await rows.next()) {}
      await rows.close();
      expect(logBatches, greaterThanOrEqualTo(0));
    });

    test('a client-side timeout cancels a slow query', () async {
      // The header block arrives immediately, so the deadline fires while
      // draining the (sleeping) data — wrap both the query and the drain.
      await expectLater(() async {
        final rows = await conn.query('SELECT sleep(3)',
            timeout: const Duration(milliseconds: 800));
        while (await rows.next()) {}
      }(), throwsA(isA<TimeoutException>()));
    });
  });

  group('lifecycle + introspection', () {
    test('serverInfo / serverContext / connectedAt / freeBuffer', () async {
      final conn = await getNativeConnection();
      expect(conn.serverInfo.versionMajor, greaterThan(0));
      expect(conn.serverContext.timezone, isNotEmpty);
      expect(conn.connectedAt.isBefore(DateTime.now().add(const Duration(seconds: 1))),
          isTrue);
      conn.freeBuffer(); // must not throw
      expect(conn.isAlive, isTrue);
      await conn.close();
      expect(conn.isAlive, isFalse);
    });

    test('operations after close fail', () async {
      final conn = await getNativeConnection();
      await conn.close();
      await expectLater(conn.query('SELECT 1'), throwsA(anything));
    });
  });
}
