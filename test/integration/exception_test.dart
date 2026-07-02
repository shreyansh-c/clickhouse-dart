// Structured server exceptions with ClickHouse error codes.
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

  test('syntax error carries syntaxError code', () async {
    try {
      await conn.exec('NOT VALID SQL AT ALL !!!');
      fail('expected ClickHouseException');
    } on ClickHouseException catch (e) {
      expect(e.code, equals(ClickHouseErrorCode.syntaxError));
      expect(e.message, isNotEmpty);
    }
  });

  test('unknown table carries unknownTable code', () async {
    try {
      await conn.exec('SELECT * FROM _dart_nonexistent_table_xyz');
      fail('expected ClickHouseException');
    } on ClickHouseException catch (e) {
      expect(e.code, equals(ClickHouseErrorCode.unknownTable));
    }
  });
}
