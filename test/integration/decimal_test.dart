// Decimal32/64/128 — two's-complement scaled integers, rendered as strings.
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

  test('Decimal32(9,2)', () async {
    final rows = await conn.query('SELECT toDecimal32(123.45, 2) AS d');
    expect(await rows.next(), isTrue);
    expect(rows.valueAt(0), equals('123.45'));
    await rows.close();
  });

  test('Decimal64(18,4)', () async {
    final rows =
        await conn.query("SELECT toDecimal64('9999999999.1234', 4) AS d");
    expect(await rows.next(), isTrue);
    expect(rows.valueAt(0), equals('9999999999.1234'));
    await rows.close();
  });

  test('Decimal128(38,6) large', () async {
    final rows = await conn.query(
        "SELECT toDecimal128('123456789012345678901234.567890', 6) AS d");
    expect(await rows.next(), isTrue);
    expect(rows.valueAt(0), equals('123456789012345678901234.567890'));
    await rows.close();
  });

  test('negative Decimal', () async {
    final rows = await conn.query('SELECT toDecimal32(-42.5, 1) AS d');
    expect(await rows.next(), isTrue);
    expect(rows.valueAt(0), equals('-42.5'));
    await rows.close();
  });
}
