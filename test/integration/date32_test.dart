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

  test('Date32 basic', () async {
    final rows = await conn.query("SELECT toDate32('2023-06-15') AS d");
    expect(await rows.next(), isTrue);
    final d = rows.valueAt(0) as DateTime;
    expect([d.year, d.month, d.day], equals([2023, 6, 15]));
    await rows.close();
  });

  test('Date32 pre-epoch (1900)', () async {
    final rows = await conn.query("SELECT toDate32('1900-01-01') AS d");
    expect(await rows.next(), isTrue);
    expect((rows.valueAt(0) as DateTime).year, equals(1900));
    await rows.close();
  });
}
