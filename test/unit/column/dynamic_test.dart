// Dynamic column edge cases: addValueWithType, type inference (incl. BigInt),
// sub-column reuse, the no-compatible-type error, and reset.
import 'package:clickhouse_dart/src/column/dynamic_column.dart';
import 'package:clickhouse_dart/src/column/registry.dart';
import 'package:clickhouse_dart/src/protocol/buffer.dart';
import 'package:clickhouse_dart/src/protocol/reader.dart';
import 'package:clickhouse_dart/src/protocol/server_context.dart';
import 'package:test/test.dart';

import 'round_trip.dart';

void main() {
  test('addValueWithType round-trips explicit-typed and null values', () async {
    final enc = DynamicColumn('c', 'Dynamic', defaultServerContext)
      ..addValueWithType(42, 'Int32')
      ..addValueWithType(null, 'String')
      ..addValueWithType('hi', 'String'); // reuses the String sub-column
    final buf = ClickHouseBuffer();
    enc.writeStatePrefix(buf);
    enc.encode(buf);
    final dec = DynamicColumn('c', 'Dynamic', defaultServerContext);
    final r = ClickHouseReader.fromBytes(buf.bytes);
    await dec.readStatePrefix(r);
    await dec.decode(r, 3);
    expect(dec.valueAt(0), equals(42));
    expect(dec.valueAt(1), isNull);
    expect(dec.valueAt(2), equals('hi'));
    enc.reset();
    expect(enc.rowCount, equals(0));
  });

  test('reuses an existing sub-column for a same-typed value', () async {
    // Two ints → the second addValue matches the Int64 sub-column created by
    // the first (exercises the sub-column-reuse fast path).
    final c = await roundTripColumn('Dynamic', [1, 2, 3]);
    expect([for (var i = 0; i < 3; i++) c.valueAt(i)], equals([1, 2, 3]));
  });

  test('infers Int128 for a BigInt value', () async {
    final big = BigInt.parse('123456789012345678901234567890');
    final c = await roundTripColumn('Dynamic', [big]);
    expect(c.valueAt(0), equals(big));
  });

  test('throws when no sub-type can hold the value', () {
    // A Map is not inferable and no existing sub-column accepts it.
    expect(
        () => columnFromType('Dynamic', 'c').addValue({'a': 1}),
        throwsA(isA<ArgumentError>()));
  });
}
