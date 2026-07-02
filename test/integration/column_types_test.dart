// clickhouse_rows_column_type.go — Rows.columnTypes metadata.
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

  test('columnTypes exposes name / databaseTypeName / nullable', () async {
    final rows = await conn.query(
        "SELECT CAST(1, 'UInt32') AS id, CAST(NULL, 'Nullable(String)') AS s");
    final types = rows.columnTypes;
    await rows.close();

    expect(types.length, equals(2));
    expect(types[0].name, equals('id'));
    expect(types[0].databaseTypeName, equals('UInt32'));
    expect(types[0].nullable, isFalse);

    expect(types[1].name, equals('s'));
    expect(types[1].nullable, isTrue);
  });

  test('columnTypes parses Decimal precision/scale', () async {
    final rows = await conn.query('SELECT toDecimal64(1.5, 4) AS d');
    final t = rows.columnTypes.single;
    await rows.close();
    expect(t.precision, equals(18));
    expect(t.scale, equals(4));
  });

  test('columnTypes parses DateTime64 precision', () async {
    final rows = await conn.query("SELECT now64(3, 'UTC') AS t");
    final t = rows.columnTypes.single;
    await rows.close();
    expect(t.precision, equals(3));
  });
}
