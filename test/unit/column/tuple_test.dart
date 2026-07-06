// Tuple edge cases: backtick field names, null tuples, structure getters,
// reset, and addValue validation.
import 'package:clickhouse_dart/src/column/registry.dart';
import 'package:clickhouse_dart/src/column/tuple_column.dart';
import 'package:test/test.dart';

import 'round_trip.dart';

void main() {
  test('named tuple with a backtick-quoted field name', () async {
    // Backtick-quoted names (e.g. dotted) are stripped to the bare name.
    final dec = await roundTripColumn('Tuple(`a.b` Int32, b String)', [
      {'a.b': 7, 'b': 'x'}
    ]);
    expect(dec.valueAt(0), equals({'a.b': 7, 'b': 'x'}));
  });

  test('null tuple defaults every sub-column', () async {
    final dec = await roundTripColumn('Tuple(Int32, String)', [null]);
    expect(dec.valueAt(0), equals([0, '']));
  });

  test('structure getters expose columns / names / named-ness', () {
    final named = columnFromType('Tuple(a Int32, b String)', 'c') as TupleColumn;
    expect(named.isNamed, isTrue);
    expect(named.fieldNames, equals(['a', 'b']));
    expect(named.columns.length, equals(2));
    final unnamed = columnFromType('Tuple(Int32, String)', 'c') as TupleColumn;
    expect(unnamed.isNamed, isFalse);
  });

  test('reset clears the sub-columns', () {
    final t = columnFromType('Tuple(Int32)', 'c')
      ..addValue([1])
      ..addValue([2]);
    expect(t.rowCount, equals(2));
    t.reset();
    expect(t.rowCount, equals(0));
  });

  group('addValue validation', () {
    test('list size mismatch throws', () {
      expect(roundTripColumn('Tuple(Int32, String)', [
        [1]
      ]), throwsA(isA<ArgumentError>()));
    });

    test('unnamed-tuple map size mismatch throws', () {
      expect(roundTripColumn('Tuple(Int32, String)', [
        {'0': 1}
      ]), throwsA(isA<ArgumentError>()));
    });

    test('a non Map/List/null value throws', () {
      expect(roundTripColumn('Tuple(Int32)', [42]),
          throwsA(isA<ArgumentError>()));
    });

    test('empty Tuple() type is rejected', () {
      expect(() => columnFromType('Tuple()', 'c'), throwsA(anything));
    });
  });
}
