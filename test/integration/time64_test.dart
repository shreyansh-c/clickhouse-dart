// Time64 is ClickHouse 25.x+; skips gracefully on older servers.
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

  test('Time64 returns a Duration (or skips on older servers)', () async {
    try {
      final rows = await conn.query("SELECT toTime64('12:34:56.789', 3) AS t");
      await rows.next();
      final d = rows.valueAt(0) as Duration;
      await rows.close();
      expect(d.inHours, equals(12));
      expect(d.inMinutes % 60, equals(34));
    } on ClickHouseException catch (e) {
      markTestSkipped('Time64 unsupported on this server: ${e.message}');
    }
  });
}
