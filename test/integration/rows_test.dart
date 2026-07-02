// Rows navigation API: valueByName, toMap, scan.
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

  test('valueByName returns the value for a named column', () async {
    final rows = await conn.query('SELECT 42 AS answer, 100 AS score');
    await rows.next();
    final answer = rows.valueByName('answer');
    final score = rows.valueByName('score');
    await rows.close();
    expect(answer, equals(42));
    expect(score, equals(100));
  });

  test('valueByName throws for an unknown column', () async {
    final rows = await conn.query('SELECT 1 AS v');
    await rows.next();
    try {
      expect(() => rows.valueByName('nonexistent'), throwsArgumentError);
    } finally {
      await rows.close();
    }
  });

  test('toMap returns every column keyed by name', () async {
    final rows = await conn.query("SELECT 'hello' AS name, 99 AS rank");
    await rows.next();
    final m = rows.toMap();
    await rows.close();
    expect(m['name'], equals('hello'));
    expect(m['rank'], equals(99));
  });

  test('scan fills a destination list positionally', () async {
    final rows = await conn.query('SELECT 7 AS x, 8 AS y');
    await rows.next();
    final dest = List<dynamic>.filled(2, null);
    rows.scan(dest);
    await rows.close();
    expect(dest, equals([7, 8]));
  });

  test('scan throws when dest length mismatches column count', () async {
    final rows = await conn.query('SELECT 1 AS v, 2 AS w');
    await rows.next();
    try {
      expect(() => rows.scan(List<dynamic>.filled(1, null)),
          throwsArgumentError);
    } finally {
      await rows.close();
    }
  });
}
