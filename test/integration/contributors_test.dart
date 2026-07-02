// Reading the system.contributors table (the list of ClickHouse contributors).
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

  test('system.contributors is readable and non-empty', () async {
    final rows = await conn.query('SELECT name FROM system.contributors LIMIT 5');
    final names = <String>[];
    while (await rows.next()) {
      names.add(rows.valueAt(0) as String);
    }
    await rows.close();
    expect(names, isNotEmpty);
  });
}
