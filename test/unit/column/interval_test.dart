// Interval columns are read-only (decode-only), so we exercise decode from
// crafted Int64 bytes plus the write-rejection and validation paths.
import 'package:clickhouse_dart/src/column/interval.dart';
import 'package:clickhouse_dart/src/column/registry.dart';
import 'package:clickhouse_dart/src/protocol/buffer.dart';
import 'package:clickhouse_dart/src/protocol/reader.dart';
import 'package:test/test.dart';

Future<IntervalColumn> decodeInterval(String kind, List<int> values) async {
  final buf = ClickHouseBuffer();
  for (final v in values) {
    buf.writeInt64(v);
  }
  final col = IntervalColumn('c', kind);
  await col.decode(ClickHouseReader.fromBytes(buf.bytes), values.length);
  return col;
}

void main() {
  test('decodes and formats with singular/plural units', () async {
    final days = await decodeInterval('IntervalDay', [3, 1, 0, -2]);
    expect(days.valueAt(0), equals('3 Days'));
    expect(days.valueAt(1), equals('1 Day')); // singular for 1
    expect(days.valueAt(2), equals('0 Days'));
    expect(days.valueAt(3), equals('-2 Days'));
  });

  test('unit derives from the type name', () async {
    expect((await decodeInterval('IntervalMonth', [1])).valueAt(0),
        equals('1 Month'));
    expect((await decodeInterval('IntervalSecond', [5])).valueAt(0),
        equals('5 Seconds'));
    expect((await decodeInterval('IntervalYear', [2])).valueAt(0),
        equals('2 Years'));
    expect((await decodeInterval('IntervalNanosecond', [7])).valueAt(0),
        equals('7 Nanoseconds'));
  });

  test('addValue is unsupported (read-only)', () {
    final col = IntervalColumn('c', 'IntervalDay');
    expect(() => col.addValue(5), throwsA(isA<UnsupportedError>()));
  });

  test('constructor rejects an unknown interval kind', () {
    expect(() => IntervalColumn('c', 'IntervalFortnight'),
        throwsA(isA<ArgumentError>()));
  });

  test('registry resolves all 11 interval kinds', () {
    const kinds = [
      'IntervalNanosecond', 'IntervalMicrosecond', 'IntervalMillisecond',
      'IntervalSecond', 'IntervalMinute', 'IntervalHour', 'IntervalDay',
      'IntervalWeek', 'IntervalMonth', 'IntervalQuarter', 'IntervalYear',
    ];
    for (final k in kinds) {
      expect(columnFromType(k, 'c'), isA<IntervalColumn>(), reason: k);
    }
  });
}
