// the structured logger callback fires
// during connection/query activity.
import 'package:clickhouse_dart/clickhouse_dart.dart';
import 'package:test/test.dart';

import '_support/test_env.dart';

void main() {
  setUpAll(() async => requireServer());

  test('logger callback receives messages during a query', () async {
    final messages = <String>[];
    final conn = await ClickHouseConnection.connect(ClickHouseOptions(
      host: testHost,
      port: testPort,
      database: testDatabase,
      username: testUser,
      password: testPassword,
      logger: (level, message, attrs) => messages.add('$level: $message'),
    ));
    try {
      final rows = await conn.query('SELECT 1');
      await rows.next();
      await rows.close();
    } finally {
      await conn.close();
    }
    // The driver logs at handshake / send-query / packet boundaries; for a live
    // connection we expect at least one message.
    expect(messages, isNotEmpty);
  });
}
