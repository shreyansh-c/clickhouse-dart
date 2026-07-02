// unit round-trip for Point.
import 'package:test/test.dart';

import 'round_trip.dart';

void main() {
  test('Point round-trips [lon, lat]', () async {
    final dec = await roundTripColumn('Point', [
      [1.5, 2.5],
      [-3.25, 4.75],
    ]);
    expect(dec.rowCount, equals(2));
    final p0 = dec.valueAt(0) as List;
    final p1 = dec.valueAt(1) as List;
    expect(p0[0], closeTo(1.5, 1e-9));
    expect(p0[1], closeTo(2.5, 1e-9));
    expect(p1[0], closeTo(-3.25, 1e-9));
    expect(p1[1], closeTo(4.75, 1e-9));
  });

  test('Ring round-trips a list of points', () async {
    final dec = await roundTripColumn('Ring', [
      [
        [0.0, 0.0],
        [1.0, 0.0],
        [1.0, 1.0],
      ],
    ]);
    final ring = dec.valueAt(0) as List;
    expect(ring.length, equals(3));
    expect((ring[2] as List)[1], closeTo(1.0, 1e-9));
  });
}
