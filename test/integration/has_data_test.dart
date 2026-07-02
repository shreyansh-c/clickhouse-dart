// `Rows.hasData` reports whether the CURRENT row (after `next()`) is valid —
// it does not peek ahead. To test for available data, use `await rows.next()`.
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

  test('hasData is true while positioned on a valid row', () async {
    final rows =
        await conn.query('SELECT number FROM system.numbers LIMIT 100');
    expect(await rows.next(), isTrue);
    expect(rows.hasData, isTrue);
    expect(rows.hasData, isTrue); // idempotent
    await rows.close();
  });

  test('an empty result never yields a row', () async {
    final rows = await conn.query('SELECT number FROM system.numbers LIMIT 0');
    expect(await rows.next(), isFalse);
    expect(rows.hasData, isFalse);
    await rows.close();
  });

  test('hasData is false after the result is fully drained', () async {
    final rows = await conn.query('SELECT number FROM system.numbers LIMIT 3');
    int n = 0;
    while (await rows.next()) {
      n++;
    }
    expect(n, equals(3));
    expect(rows.hasData, isFalse);
    await rows.close();
  });
}
