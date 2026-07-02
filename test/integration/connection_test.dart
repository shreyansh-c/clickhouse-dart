// Integration tests against a real ClickHouse instance.
// Requires Docker container: clickhouse-dart-test on localhost:9000
//   docker run -d --name clickhouse-dart-test -p 9000:9000 clickhouse/clickhouse-server:25.1

import 'package:clickhouse_dart/clickhouse_dart.dart';
import 'package:test/test.dart';

const _opts = ClickHouseOptions(
  host: 'localhost',
  port: 9000,
  database: 'default',
  username: 'default',
  password: '',
);

void main() {
  late ClickHouseConnection conn;

  setUp(() async {
    conn = await ClickHouseConnection.connect(_opts);
  });

  tearDown(() async {
    await conn.close();
  });

  test('ping', () async {
    expect(await conn.ping(), isTrue);
  });

  test('server info populated', () async {
    final info = conn.serverInfo;
    expect(info.name, isNotEmpty);
    expect(info.revision, greaterThan(0));
  });

  test('select constant', () async {
    final rows = await conn.query('SELECT 42 AS n, \'hello\' AS s');
    expect(await rows.next(), isTrue);
    expect(rows.valueAt(0), equals(42));
    expect(rows.valueAt(1), equals('hello'));
    expect(await rows.next(), isFalse);
    await rows.close();
  });

  test('select multiple rows', () async {
    final rows = await conn.query(
        'SELECT number FROM system.numbers LIMIT 5');
    final collected = <int>[];
    while (await rows.next()) {
      collected.add(rows.valueAt(0) as int);
    }
    await rows.close();
    expect(collected, equals([0, 1, 2, 3, 4]));
  });

  test('select all integer types', () async {
    final rows = await conn.query('''
      SELECT
        toUInt8(1)   AS u8,
        toUInt16(2)  AS u16,
        toUInt32(3)  AS u32,
        toUInt64(4)  AS u64,
        toInt8(-1)   AS i8,
        toInt16(-2)  AS i16,
        toInt32(-3)  AS i32,
        toInt64(-4)  AS i64
    ''');
    expect(await rows.next(), isTrue);
    expect(rows.valueAt(0), equals(1));
    expect(rows.valueAt(1), equals(2));
    expect(rows.valueAt(2), equals(3));
    expect(rows.valueAt(3), equals(4));
    expect(rows.valueAt(4), equals(-1));
    expect(rows.valueAt(5), equals(-2));
    expect(rows.valueAt(6), equals(-3));
    expect(rows.valueAt(7), equals(-4));
    await rows.close();
  });

  test('select float types', () async {
    final rows = await conn.query(
        'SELECT toFloat32(1.5) AS f32, toFloat64(2.5) AS f64');
    expect(await rows.next(), isTrue);
    expect(rows.valueAt(0), closeTo(1.5, 0.001));
    expect(rows.valueAt(1), closeTo(2.5, 0.0001));
    await rows.close();
  });

  test('select bool', () async {
    final rows = await conn.query('SELECT true AS t, false AS f');
    expect(await rows.next(), isTrue);
    expect(rows.valueAt(0), isTrue);
    expect(rows.valueAt(1), isFalse);
    await rows.close();
  });

  test('select nullable string', () async {
    final rows = await conn.query(
        "SELECT toNullable('hello') AS a, toNullable(NULL) AS b");
    expect(await rows.next(), isTrue);
    expect(rows.valueAt(0), equals('hello'));
    expect(rows.valueAt(1), isNull);
    await rows.close();
  });

  test('select Date', () async {
    final rows = await conn.query("SELECT toDate('2024-01-15') AS d");
    expect(await rows.next(), isTrue);
    final d = rows.valueAt(0) as DateTime;
    expect(d.year, equals(2024));
    expect(d.month, equals(1));
    expect(d.day, equals(15));
    await rows.close();
  });

  test('select DateTime', () async {
    final rows = await conn.query(
        "SELECT toDateTime('2024-01-15 12:30:00') AS dt");
    expect(await rows.next(), isTrue);
    final dt = rows.valueAt(0) as DateTime;
    expect(dt.year, equals(2024));
    expect(dt.month, equals(1));
    expect(dt.day, equals(15));
    await rows.close();
  });

  test('select DateTime64', () async {
    final rows = await conn.query(
        "SELECT toDateTime64('2024-01-15 12:30:00.123', 3) AS dt");
    expect(await rows.next(), isTrue);
    final dt = rows.valueAt(0) as DateTime;
    expect(dt.year, equals(2024));
    expect(dt.millisecond, equals(123));
    await rows.close();
  });

  test('select UUID', () async {
    final rows = await conn.query(
        "SELECT toUUID('550e8400-e29b-41d4-a716-446655440000') AS id");
    expect(await rows.next(), isTrue);
    expect(rows.valueAt(0),
        equals('550e8400-e29b-41d4-a716-446655440000'));
    await rows.close();
  });

  test('select column names', () async {
    final rows = await conn.query('SELECT 1 AS a, 2 AS b, 3 AS c');
    expect(rows.columnNames, equals(['a', 'b', 'c']));
    await rows.close();
  });

  test('exec DDL', () async {
    await conn.exec('CREATE TABLE IF NOT EXISTS _dart_test_tmp '
        '(id UInt32, name String) ENGINE = Memory');
    await conn.exec('DROP TABLE IF EXISTS _dart_test_tmp');
  });

  test('select large result (multiple blocks)', () async {
    final rows =
        await conn.query('SELECT number FROM system.numbers LIMIT 100000');
    int count = 0;
    int last = -1;
    while (await rows.next()) {
      last = rows.valueAt(0) as int;
      count++;
    }
    await rows.close();
    expect(count, equals(100000));
    expect(last, equals(99999));
  });
}
