// A6: custom-type marshaling end-to-end against a real server.
// A ClickHouseValuer inserts itself via a batch; a ClickHouseScannable absorbs
// the value read back. Mirrors clickhouse-go's driver.Valuer / sql.Scanner
// (examples/clickhouse_api/custom_types.go).
import 'package:clickhouse/clickhouse.dart';
import 'package:test/test.dart';

import '_support/test_env.dart';

// A domain type stored as a UInt32 but carried as a rich object in Dart.
class Money implements ClickHouseValuer, ClickHouseScannable {
  int cents;
  Money(this.cents);
  @override
  Object? toClickHouseValue() => cents; // write as the underlying UInt32
  @override
  void scanClickHouse(Object? v) => cents = (v as num).toInt(); // read back
}

void main() {
  late ClickHouseConnection conn;

  setUpAll(() async {
    await requireServer();
    conn = await getNativeConnection();
  });
  tearDownAll(() async => conn.close());

  test('a ClickHouseValuer inserts and a ClickHouseScannable reads it back',
      () async {
    await withTable(
      conn,
      'custom_money',
      'CREATE TABLE custom_money (id UInt32, price UInt32) '
          'ENGINE = MergeTree ORDER BY id',
      () async {
        final batch = await conn.prepareBatch('INSERT INTO custom_money');
        // The Money Valuer renders itself to the column's UInt32.
        batch.addRow([1, Money(1999)]);
        batch.addRow([2, Money(4550)]);
        // Column-oriented append also unwraps the Valuer.
        batch.column(0).appendRow(3);
        batch.column(1).appendRow(Money(100));
        await batch.send();

        final rows = await conn.query(
            'SELECT id, price FROM custom_money ORDER BY id');

        final prices = <int, int>{};
        while (await rows.next()) {
          final id = rows.get<int>(0);
          // Scan the price column into a Money via the Scannable hook.
          final m = rows.scanIntoByName('price', Money(0));
          prices[id] = m.cents;
        }
        await rows.close();

        expect(prices, equals({1: 1999, 2: 4550, 3: 100}));
      },
    );
  });

  test('appendFromMap unwraps a Valuer for a named insert', () async {
    await withTable(
      conn,
      'custom_money2',
      'CREATE TABLE custom_money2 (id UInt32, price UInt32) '
          'ENGINE = MergeTree ORDER BY id',
      () async {
        final batch = await conn.prepareBatch('INSERT INTO custom_money2');
        batch.appendFromMap({'id': 10, 'price': Money(777)});
        await batch.send();

        final row =
            await conn.queryRow('SELECT price FROM custom_money2 WHERE id = 10');
        expect(row!['price'], equals(777));
      },
    );
  });
}
