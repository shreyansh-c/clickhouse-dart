// unit round-trip.
import 'package:test/test.dart';

import 'round_trip.dart';

void main() {
  test('Variant(Int64, String) round-trips each alternative', () async {
    final dec =
        await roundTripColumn('Variant(Int64, String)', ['hello', 42, null]);
    expect(dec.rowCount, equals(3));
    expect(dec.valueAt(0), equals('hello'));
    expect(dec.valueAt(1), equals(42));
    expect(dec.valueAt(2), isNull);
  });
}
