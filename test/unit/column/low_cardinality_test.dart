// unit round-trip + key-width + decode-validation coverage.
import 'package:clickhouse_dart/src/column/registry.dart';
import 'package:clickhouse_dart/src/protocol/buffer.dart';
import 'package:clickhouse_dart/src/protocol/reader.dart';
import 'package:test/test.dart';

import 'round_trip.dart';

// serialization-flag bits (mirrors low_cardinality_column.dart)
const _globalDict = 1 << 8;
const _additionalKeys = 1 << 9;

Future<void> _decodeSerType(int serType) async {
  final buf = ClickHouseBuffer()..writeInt64(serType);
  final col = columnFromType('LowCardinality(String)', 'c');
  await col.decode(ClickHouseReader.fromBytes(buf.bytes), 1);
}

void main() {
  test('LowCardinality(String) round-trips with a shared dictionary', () async {
    final dec = await roundTripColumn(
        'LowCardinality(String)', ['x', 'y', 'x', 'z', 'y']);
    final got = [for (int i = 0; i < dec.rowCount; i++) dec.valueAt(i)];
    expect(got, equals(['x', 'y', 'x', 'z', 'y']));
  });

  test('LowCardinality(String) with a single repeated value', () async {
    final dec =
        await roundTripColumn('LowCardinality(String)', ['a', 'a', 'a']);
    expect([for (int i = 0; i < dec.rowCount; i++) dec.valueAt(i)],
        equals(['a', 'a', 'a']));
  });

  test('a >256-entry dictionary uses UInt16 keys and round-trips', () async {
    // 300 distinct values + the null sentinel → dict size 301 → UInt16 index
    // serialization (exercises both the UInt16 encode and decode branches).
    final values = [for (var i = 0; i < 300; i++) 'v$i'];
    final dec = await roundTripColumn('LowCardinality(String)', values);
    expect(dec.rowCount, equals(300));
    expect(dec.valueAt(0), equals('v0'));
    expect(dec.valueAt(299), equals('v299'));
  });

  group('decode validation', () {
    test('rejects a global-dictionary serialization', () {
      expect(() => _decodeSerType(_globalDict), throwsA(isA<Exception>()));
    });

    test('rejects a missing additional-keys bit', () {
      expect(() => _decodeSerType(0), throwsA(isA<Exception>()));
    });

    test('rejects an invalid key-index type', () {
      // additional-keys set, but key type 5 is out of the UInt8..UInt64 range.
      expect(() => _decodeSerType(_additionalKeys | 5),
          throwsA(isA<Exception>()));
    });
  });
}
