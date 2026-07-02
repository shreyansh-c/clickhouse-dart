// Time is ClickHouse 25.x+; the suite skips gracefully on older servers.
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

  test('Time returns a Duration (or skips on older servers)', () async {
    try {
      final rows = await conn.query("SELECT CAST('12:34:56' AS Time) AS t");
      await rows.next();
      final d = rows.valueAt(0) as Duration;
      await rows.close();
      expect(d.inHours, equals(12));
      expect(d.inMinutes % 60, equals(34));
      expect(d.inSeconds % 60, equals(56));
    } on ClickHouseException catch (e) {
      markTestSkipped('Time type unsupported on this server: ${e.message}');
    }
  });
}
