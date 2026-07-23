// Unit tests for column types whose logic is exercisable without a server:
// BFloat16 bit-packing and the SharedVariant marker column.
import 'package:clickhouse/src/column/bfloat16.dart';
import 'package:clickhouse/src/column/registry.dart';
import 'package:clickhouse/src/protocol/buffer.dart';
import 'package:clickhouse/src/protocol/reader.dart';
import 'package:test/test.dart';

void main() {
  group('BFloat16', () {
    test('round-trips within bf16 precision', () async {
      final col = BFloat16Column('x')
        ..addValue(1.0)
        ..addValue(-2.5)
        ..addValue(0.0);
      final buf = ClickHouseBuffer();
      col.encode(buf);

      final dec = BFloat16Column('x');
      await dec.decode(ClickHouseReader.fromBytes(buf.bytes), 3);
      // BF16 has 7 mantissa bits — tolerate the expected precision loss.
      expect(dec.valueAt(0), closeTo(1.0, 0.01));
      expect(dec.valueAt(1), closeTo(-2.5, 0.05));
      expect(dec.valueAt(2), equals(0.0));
    });

    test('registry resolves BFloat16', () {
      expect(columnFromType('BFloat16', 'x').type, equals('BFloat16'));
    });
  });

  // B3: Column.scanType reports the reified Dart value type (≈ Go ScanType()).
  group('scanType', () {
    test('scalar columns report their concrete Dart value type', () {
      expect(columnFromType('Int32', 'c').scanType, equals(int));
      expect(columnFromType('UInt64', 'c').scanType, equals(int));
      expect(columnFromType('Float64', 'c').scanType, equals(double));
      expect(columnFromType('String', 'c').scanType, equals(String));
      expect(columnFromType('Bool', 'c').scanType, equals(bool));
      expect(columnFromType('DateTime', 'c').scanType, equals(DateTime));
      expect(columnFromType('Int128', 'c').scanType, equals(BigInt));
    });

    test('composite / nullable columns report Object? (nullable Object)', () {
      // `Object?` reifies to the same Type as `Object` at runtime; assert the
      // composites are NOT reported as a concrete scalar type.
      for (final t in [
        'Nullable(Int32)',
        'Array(Int32)',
        'Tuple(Int32, String)',
        'Map(String, Int32)',
      ]) {
        final st = columnFromType(t, 'c').scanType;
        expect(st, isNot(equals(int)), reason: t);
        expect(st, isNot(equals(String)), reason: t);
      }
    });
  });

  group('SharedVariant', () {
    test('registry resolves it to a String-backed column', () {
      final col = columnFromType('SharedVariant', 'col');
      expect(col.type, equals('SharedVariant'));
      col.addValue('hello');
      col.addValue('world');
      expect(col.rowCount, equals(2));
      expect(col.valueAt(0), equals('hello'));
    });
  });
}
