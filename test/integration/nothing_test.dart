// Nothing / Array(Nothing) — the type of an empty array literal.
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

  test('empty array literal (Array(Nothing)) decodes to an empty list', () async {
    final rows = await conn.query('SELECT [] AS a');
    await rows.next();
    final a = rows.valueAt(0) as List;
    await rows.close();
    expect(a, isEmpty);
  });

  test('NULL literal (Nullable(Nothing)) decodes to null', () async {
    final rows = await conn.query('SELECT NULL AS n');
    await rows.next();
    final n = rows.valueAt(0);
    await rows.close();
    expect(n, isNull);
  });
}
