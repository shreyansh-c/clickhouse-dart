// Verifies bind() output actually executes correctly on the server.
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

  Future<Object?> scalar(String sql) async {
    final rows = await conn.query(sql);
    await rows.next();
    final v = rows.valueAt(0);
    await rows.close();
    return v;
  }

  test('positional ? binding', () async {
    expect(await scalar(bind('SELECT ? + ?', [3, 4])), equals(7));
  });

  test('numeric \$N binding (reordered)', () async {
    final rows = await conn.query(bind(r'SELECT $2, $1', ['hello', 'world']));
    await rows.next();
    final a = rows.valueAt(0);
    final b = rows.valueAt(1);
    await rows.close();
    expect(a, equals('world'));
    expect(b, equals('hello'));
  });

  test('named @name binding', () async {
    expect(await scalar(bind('SELECT @x * @y', {'x': 6, 'y': 7})), equals(42));
  });

  test('single-quote inside a string arg is escaped', () async {
    expect(await scalar(bind('SELECT ?', ["it's"])), equals("it's"));
  });
}
