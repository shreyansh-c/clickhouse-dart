// Unit tests for column types whose logic is exercisable without a server:
// BFloat16 bit-packing and the SharedVariant marker column.
import 'package:clickhouse_dart/src/column/bfloat16.dart';
import 'package:clickhouse_dart/src/column/registry.dart';
import 'package:clickhouse_dart/src/protocol/buffer.dart';
import 'package:clickhouse_dart/src/protocol/reader.dart';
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
