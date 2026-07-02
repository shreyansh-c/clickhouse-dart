// Server-side {name:Type} parameter binding.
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

  test('String parameter', () async {
    final rows = await conn.query(
      'SELECT {name:String} AS greeting',
      parameters: {'name': 'hello world'},
    );
    expect(await rows.next(), isTrue);
    expect(rows.valueAt(0), equals('hello world'));
    await rows.close();
  });

  test('UInt64 parameter in WHERE', () async {
    final rows = await conn.query(
      'SELECT number FROM system.numbers WHERE number = {n:UInt64} LIMIT 1',
      parameters: {'n': '42'},
    );
    expect(await rows.next(), isTrue);
    expect(rows.valueAt(0), equals(42));
    await rows.close();
  });
}
