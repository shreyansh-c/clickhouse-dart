// Small edge/reset/error paths across several column types.
import 'dart:typed_data';

import 'package:clickhouse_dart/clickhouse_dart.dart' show ColumnConverterError;
import 'package:clickhouse_dart/src/column/registry.dart';
import 'package:clickhouse_dart/src/protocol/buffer.dart';
import 'package:clickhouse_dart/src/protocol/reader.dart';
import 'package:test/test.dart';

void main() {
  test('BFloat16 accepts int (num→double), rejects non-num, resets', () {
    final c = columnFromType('BFloat16', 'c')..addValue(5);
    expect(c.valueAt(0), equals(5.0));
    expect(() => c.addValue('x'), throwsA(isA<ArgumentError>()));
    c.reset();
    expect(c.rowCount, equals(0));
  });

  test('FixedString handles null (zeros) and Uint8List input, resets', () {
    final c = columnFromType('FixedString(4)', 'c')
      ..addValue(null)
      ..addValue(Uint8List.fromList([1, 2]));
    expect(c.valueAt(0), equals(Uint8List(4)));
    expect(c.valueAt(1), equals(Uint8List.fromList([1, 2, 0, 0])));
    c.reset();
    expect(c.rowCount, equals(0));
  });

  test('SimpleAggregateFunction delegates rowCount/type and resets', () {
    final c = columnFromType('SimpleAggregateFunction(sum, Int64)', 'c')
      ..addValue(7);
    expect(c.type, contains('SimpleAggregateFunction'));
    expect(c.rowCount, equals(1));
    expect(c.valueAt(0), equals(7));
    c.reset();
    expect(c.rowCount, equals(0));
  });

  group('Enum8', () {
    final type = "Enum8('a' = 1, 'b' = 2)";
    test('null maps to the first declared value', () {
      final c = columnFromType(type, 'c')..addValue(null);
      expect(c.valueAt(0), equals('a'));
    });
    test('a valid int value maps to its name', () {
      final c = columnFromType(type, 'c')..addValue(2);
      expect(c.valueAt(0), equals('b'));
    });
    test('unknown name / unknown int / wrong type all throw', () {
      final c = columnFromType(type, 'c');
      expect(() => c.addValue('z'), throwsA(isA<ColumnConverterError>()));
      expect(() => c.addValue(99), throwsA(isA<ColumnConverterError>()));
      expect(() => c.addValue(3.14), throwsA(isA<ColumnConverterError>()));
    });
    test('decoding an out-of-set value falls back to its number', () async {
      final c = columnFromType(type, 'c');
      await c.decode(ClickHouseReader.fromBytes(Uint8List.fromList([99])), 1);
      expect(c.valueAt(0), equals('99'));
    });
  });

  test('Nothing counts rows and resets', () {
    final c = columnFromType('Nothing', 'c')
      ..addValue(null)
      ..addValue(null);
    expect(c.rowCount, equals(2));
    expect(c.valueAt(0), isNull);
    c.reset();
    expect(c.rowCount, equals(0));
  });

  test('Interval type/encode(no-op)/reset', () async {
    final col = columnFromType('IntervalDay', 'c');
    expect(col.type, equals('IntervalDay'));
    col.encode(ClickHouseBuffer()); // no-op, must not throw
    final buf = ClickHouseBuffer()..writeInt64(3);
    await col.decode(ClickHouseReader.fromBytes(buf.bytes), 1);
    expect(col.rowCount, equals(1));
    col.reset();
    expect(col.rowCount, equals(0));
  });

  test('Date32 type and reset', () {
    final c = columnFromType('Date32', 'c')..addValue(DateTime.utc(2000));
    expect(c.type, equals('Date32'));
    expect(c.rowCount, equals(1));
    c.reset();
    expect(c.rowCount, equals(0));
  });

  test('reset clears every remaining column type', () {
    for (final t in [
      'Float32', 'Float64', 'Bool', 'Nullable(Int32)', 'IPv4', 'IPv6',
      'UUID', 'String', 'Date', 'DateTime', 'Time', 'Time64(3)',
      'Map(String, Int32)', 'Variant(Int64, String)', 'Decimal(9, 2)',
    ]) {
      final c = columnFromType(t, 'c')..addValue(null);
      expect(c.rowCount, equals(1), reason: t);
      c.reset();
      expect(c.rowCount, equals(0), reason: t);
    }
  });

  test('Nullable valueAt returns null for a null row', () async {
    final c = columnFromType('Nullable(Int32)', 'c')
      ..addValue(null)
      ..addValue(5);
    expect(c.valueAt(0), isNull);
    expect(c.valueAt(1), equals(5));
  });
}
