// A6: custom-type marshaling — ClickHouseValuer (write) + ClickHouseScannable
// (read), the Dart analogues of Go's driver.Valuer / sql.Scanner.
import 'dart:async';

import 'package:clickhouse/clickhouse.dart';
import 'package:clickhouse/src/batch.dart';
import 'package:clickhouse/src/column/integers.dart';
import 'package:clickhouse/src/column/string.dart';
import 'package:clickhouse/src/protocol/block.dart';
import 'package:test/test.dart';

// A user type that renders itself to a column-native value on write.
class UserId implements ClickHouseValuer {
  final int raw;
  const UserId(this.raw);
  @override
  Object? toClickHouseValue() => raw;
}

// A user type that absorbs a decoded value on read.
class Celsius implements ClickHouseScannable {
  double? value;
  @override
  void scanClickHouse(Object? v) {
    value = (v as num).toDouble();
  }
}

ClickHouseBatch makeBatch() {
  final block = Block(
    columnNames: ['id', 'name'],
    columns: [UInt32Column('id'), StringColumn('name')],
  );
  return createBatch(block, () async {}, () {});
}

Rows singleRow(int id, String name) {
  final block = Block(columnNames: [
    'id',
    'name'
  ], columns: [
    UInt32Column('id')..addValue(id),
    StringColumn('name')..addValue(name),
  ]);
  final ctrl = StreamController<Block>()..close();
  return Rows(firstBlock: block, stream: ctrl.stream);
}

void main() {
  group('ClickHouseValuer (write)', () {
    test('unwrapClickHouseValue unwraps a Valuer, passes others through', () {
      expect(unwrapClickHouseValue(const UserId(42)), equals(42));
      expect(unwrapClickHouseValue(7), equals(7));
      expect(unwrapClickHouseValue('x'), equals('x'));
      expect(unwrapClickHouseValue(null), isNull);
    });

    test('addRow unwraps a Valuer into the column', () {
      final batch = makeBatch();
      batch.addRow([const UserId(99), 'alice']);
      expect(batch.rows, equals(1));
      expect(batch.column(0).rowCount, equals(1));
    });

    test('BatchColumn.appendRow / appendSlice unwrap Valuers', () {
      final batch = makeBatch();
      batch.column(0).appendRow(const UserId(1));
      batch.column(0).appendSlice([const UserId(2), const UserId(3)]);
      expect(batch.column(0).rowCount, equals(3));
    });

    test('appendFromMap unwraps Valuers', () {
      final batch = makeBatch();
      batch.appendFromMap({'id': const UserId(5), 'name': 'bob'});
      expect(batch.rows, equals(1));
    });
  });

  group('ClickHouseScannable (read)', () {
    test('scanInto populates a destination from a column value', () async {
      final rows = singleRow(21, 'x');
      await rows.next();
      final c = rows.scanInto(0, Celsius());
      expect(c.value, equals(21.0));
      await rows.close();
    });

    test('scanIntoByName resolves the column by name', () async {
      final rows = singleRow(37, 'y');
      await rows.next();
      final c = rows.scanIntoByName('id', Celsius());
      expect(c.value, equals(37.0));
      await rows.close();
    });

    test('scanInto returns the same instance for chaining', () async {
      final rows = singleRow(5, 'z');
      await rows.next();
      final dest = Celsius();
      expect(identical(rows.scanInto(0, dest), dest), isTrue);
      await rows.close();
    });
  });
}
