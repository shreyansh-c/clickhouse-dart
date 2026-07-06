// Unit round-trip coverage for the composite/wrapper columns:
// Nullable, Array (incl. nested + nullable inner), Map, Tuple (named + unnamed),
// Nested, LowCardinality (incl. Nullable inner), SimpleAggregateFunction.
import 'package:test/test.dart';

import 'round_trip.dart';

void main() {
  group('Nullable', () {
    test('Nullable(Int32) preserves nulls', () async {
      final c = await roundTripColumn('Nullable(Int32)', [1, null, 3]);
      expect([c.valueAt(0), c.valueAt(1), c.valueAt(2)], equals([1, null, 3]));
    });
    test('Nullable(String) preserves nulls', () async {
      final c = await roundTripColumn('Nullable(String)', ['a', null]);
      expect([c.valueAt(0), c.valueAt(1)], equals(['a', null]));
    });
  });

  group('Array', () {
    test('Array(Int32) incl. empty', () async {
      final c = await roundTripColumn('Array(Int32)', [[1, 2, 3], <int>[], [4]]);
      expect(c.valueAt(0), equals([1, 2, 3]));
      expect(c.valueAt(1), equals(<int>[]));
      expect(c.valueAt(2), equals([4]));
    });
    test('nested Array(Array(Int32))', () async {
      final c = await roundTripColumn('Array(Array(Int32))', [
        [[1, 2], [3]],
        [<int>[]],
      ]);
      expect(c.valueAt(0), equals([[1, 2], [3]]));
      expect(c.valueAt(1), equals([<int>[]]));
    });
    test('Array(Nullable(String)) preserves inner nulls', () async {
      final c = await roundTripColumn('Array(Nullable(String))', [
        ['a', null, 'b']
      ]);
      expect(c.valueAt(0), equals(['a', null, 'b']));
    });
  });

  group('Map', () {
    test('Map(String, Int32) incl. empty', () async {
      final c = await roundTripColumn('Map(String, Int32)', [
        {'a': 1, 'b': 2},
        <String, int>{},
      ]);
      expect(c.valueAt(0), equals({'a': 1, 'b': 2}));
      expect(c.valueAt(1), equals(<Object?, Object?>{}));
    });
    test('Map(Int32, String)', () async {
      final c = await roundTripColumn('Map(Int32, String)', [
        {1: 'a', 2: 'b'}
      ]);
      expect(c.valueAt(0), equals({1: 'a', 2: 'b'}));
    });
  });

  group('Tuple', () {
    test('unnamed → List', () async {
      final c = await roundTripColumn('Tuple(Int32, String)', [
        [1, 'x']
      ]);
      expect(c.valueAt(0), equals([1, 'x']));
    });
    test('named → Map', () async {
      final c = await roundTripColumn('Tuple(a Int32, b String)', [
        {'a': 1, 'b': 'x'}
      ]);
      expect(c.valueAt(0), equals({'a': 1, 'b': 'x'}));
    });
    test('named tuple rejects a value missing a field', () async {
      // addValue validation path (throws before any encode).
      expect(
          () => roundTripColumn('Tuple(a Int32, b String)', [
                {'a': 1}
              ]),
          throwsA(isA<ArgumentError>()));
    });
  });

  group('Nested', () {
    test('Nested(x, y) → Array(Tuple) of row maps', () async {
      final c = await roundTripColumn('Nested(x Int32, y String)', [
        [
          {'x': 1, 'y': 'a'},
          {'x': 2, 'y': 'b'},
        ]
      ]);
      expect(c.valueAt(0), equals([
        {'x': 1, 'y': 'a'},
        {'x': 2, 'y': 'b'},
      ]));
    });
  });

  group('LowCardinality', () {
    test('LowCardinality(String) dedupes but preserves order', () async {
      final c =
          await roundTripColumn('LowCardinality(String)', ['a', 'a', 'b', 'a']);
      expect([for (var i = 0; i < 4; i++) c.valueAt(i)],
          equals(['a', 'a', 'b', 'a']));
    });
    test('LowCardinality(Nullable(String)) keeps nulls', () async {
      final c = await roundTripColumn(
          'LowCardinality(Nullable(String))', ['a', null, 'a']);
      expect([for (var i = 0; i < 3; i++) c.valueAt(i)],
          equals(['a', null, 'a']));
    });
  });

  group('SimpleAggregateFunction', () {
    test('delegates to its inner type', () async {
      final c = await roundTripColumn(
          'SimpleAggregateFunction(sum, Int64)', [1, 2, 3]);
      expect([for (var i = 0; i < 3; i++) c.valueAt(i)], equals([1, 2, 3]));
    });
  });
}
