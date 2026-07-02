// unit round-trip.
import 'package:test/test.dart';

import 'round_trip.dart';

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
}
