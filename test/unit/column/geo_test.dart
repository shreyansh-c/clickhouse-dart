// unit round-trip for Point.
import 'package:clickhouse_dart/clickhouse_dart.dart';
import 'package:test/test.dart';

import 'round_trip.dart';

void main() {
  test('Point round-trips [lon, lat]', () async {
    final dec = await roundTripColumn('Point', [
      [1.5, 2.5],
      [-3.25, 4.75],
    ]);
    expect(dec.rowCount, equals(2));
    final p0 = dec.valueAt(0) as GeoPoint;
    final p1 = dec.valueAt(1) as GeoPoint;
    expect(p0.lon, closeTo(1.5, 1e-9));
    expect(p0.lat, closeTo(2.5, 1e-9));
    expect(p1.lon, closeTo(-3.25, 1e-9));
    expect(p1.lat, closeTo(4.75, 1e-9));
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
    expect((ring[2] as GeoPoint).lat, closeTo(1.0, 1e-9));
  });
}
