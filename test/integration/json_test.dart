// JSON object-mode (v3) round-trip. Requires enable_json_type=1.
import 'package:clickhouse_dart/clickhouse_dart.dart';
import 'package:test/test.dart';

import '_support/test_env.dart';

void main() {
  late ClickHouseConnection conn;

  setUpAll(() async {
    await requireServer();
    conn = await getNativeConnection(settings: {'enable_json_type': 1});
  });
  tearDownAll(() async => conn.close());

  test('JSON column decodes to a path-keyed Map', () async {
    try {
      await conn.exec('DROP TABLE IF EXISTS test_json');
      await conn.exec('CREATE TABLE test_json (d JSON) ENGINE = Memory');
      await conn.exec(
          'INSERT INTO test_json VALUES (\'{"key":"value","n":42}\')');
      final rows = await conn.query('SELECT d FROM test_json');
      await rows.next();
      final v = rows.valueAt(0);
      await rows.close();
      await conn.exec('DROP TABLE IF EXISTS test_json');

      expect(v, isA<Map>());
      final m = v as Map;
      expect(m['key'], equals('value'));
      // Numeric JSON paths surface via the Dynamic sub-column.
      expect(m['n'].toString(), equals('42'));
    } on ClickHouseException catch (e) {
      await conn.exec('DROP TABLE IF EXISTS test_json').catchError((_) {});
      markTestSkipped('JSON type unavailable on this server: ${e.message}');
    }
  });
}
