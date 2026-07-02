// Int128 / UInt128 / Int256 / UInt256 — 16/32-byte little-endian, BigInt-valued.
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

  test('UInt128 zero + large literals', () async {
    var rows = await conn.query('SELECT toUInt128(0) AS v');
    expect(await rows.next(), isTrue);
    expect(rows.valueAt(0), equals(BigInt.zero));
    await rows.close();

    rows = await conn.query('SELECT toUInt128(123456789012345678) AS v');
    expect(await rows.next(), isTrue);
    expect(rows.valueAt(0), equals(BigInt.parse('123456789012345678')));
    await rows.close();
  });

  test('UInt128 round-trip via table', () async {
    await withTable(
      conn,
      'test_u128',
      'CREATE TABLE test_u128 (v UInt128) ENGINE = Memory',
      () async {
        await conn.exec(
            'INSERT INTO test_u128 VALUES (100), (200), (999999999999999999)');
        final rows = await conn.query('SELECT v FROM test_u128 ORDER BY v');
        final vals = <BigInt>[];
        while (await rows.next()) {
          vals.add(rows.valueAt(0) as BigInt);
        }
        await rows.close();
        expect(vals, equals([
          BigInt.from(100),
          BigInt.from(200),
          BigInt.parse('999999999999999999'),
        ]));
      },
    );
  });

  test('Int128 positive + negative literals', () async {
    var rows = await conn.query('SELECT toInt128(42) AS v');
    expect(await rows.next(), isTrue);
    expect(rows.valueAt(0), equals(BigInt.from(42)));
    await rows.close();

    rows = await conn.query('SELECT toInt128(-1) AS v');
    expect(await rows.next(), isTrue);
    expect(rows.valueAt(0), equals(BigInt.from(-1)));
    await rows.close();
  });

  test('Int128 round-trip with negatives via table', () async {
    await withTable(
      conn,
      'test_i128',
      'CREATE TABLE test_i128 (v Int128) ENGINE = Memory',
      () async {
        await conn.exec('INSERT INTO test_i128 VALUES '
            '(-9999999999999999), (0), (9999999999999999)');
        final rows = await conn.query('SELECT v FROM test_i128 ORDER BY v');
        final vals = <BigInt>[];
        while (await rows.next()) {
          vals.add(rows.valueAt(0) as BigInt);
        }
        await rows.close();
        expect(vals, equals([
          BigInt.parse('-9999999999999999'),
          BigInt.zero,
          BigInt.parse('9999999999999999'),
        ]));
      },
    );
  });

  test('UInt256 / Int256 literals', () async {
    var rows = await conn.query('SELECT toUInt256(0) AS v');
    expect(await rows.next(), isTrue);
    expect(rows.valueAt(0), equals(BigInt.zero));
    await rows.close();

    rows = await conn.query('SELECT toInt256(-12345) AS v');
    expect(await rows.next(), isTrue);
    expect(rows.valueAt(0), equals(BigInt.from(-12345)));
    await rows.close();
  });
}
