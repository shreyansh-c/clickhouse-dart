// Enum8 / Enum16 insert + select round-trip against a live server.

import 'package:clickhouse_dart/clickhouse_dart.dart';
import 'package:test/test.dart';

import '_support/test_env.dart';

void main() {
  late ClickHouseConnection conn;

  setUpAll(() async {
    await requireServer();
    conn = await getNativeConnection();
  });

  tearDownAll(() async {
    await conn.close();
  });

  test('simple Enum round-trips the name', () async {
    await withTable(
      conn,
      'test_enum',
      "CREATE TABLE test_enum (Col1 Enum('hello' = 1, 'world' = 2)) "
          'ENGINE MergeTree() ORDER BY tuple()',
      () async {
        final batch = await conn.prepareBatch('INSERT INTO test_enum');
        batch.addRow(['hello']);
        await batch.send();

        final rows = await conn.query('SELECT Col1 FROM test_enum');
        expect(await rows.next(), isTrue);
        expect(rows.valueAt(0), equals('hello'));
        expect(await rows.next(), isFalse);
        await rows.close();
      },
    );
  });

  test('Enum8 + Enum16 columns round-trip', () async {
    await withTable(
      conn,
      'test_enum2',
      "CREATE TABLE test_enum2 ("
          "Col1 Enum8('hello' = 1, 'world' = 2), "
          "Col2 Enum16('a' = 300, 'b' = -300)"
          ') ENGINE MergeTree() ORDER BY tuple()',
      () async {
        final batch = await conn.prepareBatch('INSERT INTO test_enum2');
        batch.addRow(['world', 'b']);
        batch.addRow(['hello', 'a']);
        await batch.send();

        final rows =
            await conn.query('SELECT Col1, Col2 FROM test_enum2 ORDER BY Col1');
        final got = <List<Object?>>[];
        while (await rows.next()) {
          got.add([rows.valueAt(0), rows.valueAt(1)]);
        }
        await rows.close();
        expect(got, containsAll(<List<Object?>>[
          ['hello', 'a'],
          ['world', 'b'],
        ]));
      },
    );
  });

  test('inserting an undeclared enum name throws', () async {
    await withTable(
      conn,
      'test_enum3',
      "CREATE TABLE test_enum3 (Col1 Enum('hello' = 1)) "
          'ENGINE MergeTree() ORDER BY tuple()',
      () async {
        final batch = await conn.prepareBatch('INSERT INTO test_enum3');
        expect(() => batch.addRow(['nope']),
            throwsA(isA<ColumnConverterError>()));
      },
    );
  });
}
