// The composed ClientInfo product string is sent and recorded in query_log.
import 'package:clickhouse_dart/clickhouse_dart.dart';
import 'package:test/test.dart';

import '_support/test_env.dart';

void main() {
  setUpAll(() async => requireServer());

  test('ClientInfo products appear in system.query_log.client_name', () async {
    final queryId = 'dart-ci-${DateTime.now().microsecondsSinceEpoch}';
    final conn = await ClickHouseConnection.connect(ClickHouseOptions(
      host: testHost,
      port: testPort,
      database: testDatabase,
      username: testUser,
      password: testPassword,
      clientInfo: const ClientInfo(products: [(name: 'dart-app', version: '9.9')]),
    ));
    try {
      final r = await conn.query('SELECT 1', queryId: queryId);
      await r.next();
      await r.close();

      await conn.exec('SYSTEM FLUSH LOGS');
      final log = await conn.query(
        "SELECT client_name FROM system.query_log "
        "WHERE query_id = {qid:String} AND type = 'QueryStart' LIMIT 1",
        parameters: {'qid': queryId},
      );
      String? clientName;
      if (await log.next()) clientName = log.valueAt(0) as String;
      await log.close();

      expect(clientName, isNotNull,
          reason: 'query_log row for $queryId should exist after FLUSH LOGS');
      expect(clientName, contains('dart-app/9.9'));
    } finally {
      await conn.close();
    }
  });
}
