import 'package:test/test.dart';
import 'package:clickhouse_dart/clickhouse_dart.dart';
import 'package:clickhouse_dart/src/column/enum_column.dart';
import 'package:clickhouse_dart/src/column/registry.dart';
import 'package:clickhouse_dart/src/protocol/buffer.dart';
import 'package:clickhouse_dart/src/protocol/reader.dart';

void main() {
  group('Enum type parsing', () {
    test('parses names and (possibly negative) values', () {
      final m = parseEnumType("Enum8('a' = 1, 'b' = -2, 'c' = 3)");
      expect(m.iv, equals({'a': 1, 'b': -2, 'c': 3}));
      expect(m.vi[-2], equals('b'));
    });

    test('unescapes \\\' and \\\\ in names', () {
      final m = parseEnumType(r"Enum8('a\'b' = 1, 'c\\d' = 2)");
      expect(m.iv.containsKey("a'b"), isTrue);
      expect(m.iv.containsKey(r'c\d'), isTrue);
    });

    test('rejects empty enum', () {
      expect(() => parseEnumType('Enum8()'), throwsA(isA<ColumnConverterError>()));
    });
  });

  group('Enum8 string mapping (valueAt returns the name)', () {
    test('valueAt returns the name; addValue accepts name or int', () async {
      final col = Enum8Column('e', "Enum8('red' = 1, 'green' = 2, 'blue' = -3)");
      col.addValue('red');
      col.addValue(-3);
      col.addValue('green');
      expect(col.rowCount, equals(3));

      final buf = ClickHouseBuffer();
      col.encode(buf);

      final dec = Enum8Column('e', "Enum8('red' = 1, 'green' = 2, 'blue' = -3)");
      await dec.decode(ClickHouseReader.fromBytes(buf.bytes), 3);
      expect(dec.valueAt(0), equals('red'));
      expect(dec.valueAt(1), equals('blue'));
      expect(dec.valueAt(2), equals('green'));
    });

    test('unknown name throws', () {
      final col = Enum8Column('e', "Enum8('a' = 1)");
      expect(() => col.addValue('nope'), throwsA(isA<ColumnConverterError>()));
    });

    test('unknown int throws', () {
      final col = Enum8Column('e', "Enum8('a' = 1)");
      expect(() => col.addValue(99), throwsA(isA<ColumnConverterError>()));
    });
  });

  group('Enum16 string mapping', () {
    test('round-trips names through the wire', () async {
      final col = Enum16Column('e', "Enum16('x' = 300, 'y' = -300)");
      col.addValue('x');
      col.addValue('y');
      final buf = ClickHouseBuffer();
      col.encode(buf);
      final dec = Enum16Column('e', "Enum16('x' = 300, 'y' = -300)");
      await dec.decode(ClickHouseReader.fromBytes(buf.bytes), 2);
      expect(dec.valueAt(0), equals('x'));
      expect(dec.valueAt(1), equals('y'));
    });
  });

  group('registry', () {
    test('resolves Enum8/Enum16 to string-mapped columns', () {
      final c8 = columnFromType("Enum8('a' = 1)", 'e');
      expect(c8, isA<Enum8Column>());
      final c16 = columnFromType("Enum16('a' = 1)", 'e');
      expect(c16, isA<Enum16Column>());
    });
  });
}
