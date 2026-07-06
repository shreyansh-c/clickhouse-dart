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

  test('Point accepts record inputs and null', () async {
    final dec = await roundTripColumn('Point', [
      (1.0, 2.0), // positional record
      (lon: 3.0, lat: 4.0), // named record
      null, // → (0, 0)
    ]);
    expect((dec.valueAt(0) as GeoPoint).lon, closeTo(1.0, 1e-9));
    expect((dec.valueAt(1) as GeoPoint).lat, closeTo(4.0, 1e-9));
    expect((dec.valueAt(2) as GeoPoint), equals((lon: 0.0, lat: 0.0)));
  });

  test('Point rejects a non-point value', () async {
    await expectLater(
        roundTripColumn('Point', ['nope']), throwsA(isA<ArgumentError>()));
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

  test('LineString round-trips', () async {
    final dec = await roundTripColumn('LineString', [
      [
        [0.0, 0.0],
        [2.0, 3.0],
      ],
    ]);
    final ls = dec.valueAt(0) as List;
    expect(ls.length, equals(2));
    expect((ls[1] as GeoPoint).lon, closeTo(2.0, 1e-9));
  });

  test('Polygon round-trips (list of rings)', () async {
    final oneRing = [
      [0.0, 0.0],
      [1.0, 0.0],
      [1.0, 1.0],
    ];
    final dec = await roundTripColumn('Polygon', [
      [oneRing],
    ]);
    final poly = dec.valueAt(0) as List;
    expect(poly.length, equals(1)); // one ring
    expect((poly[0] as List).length, equals(3)); // three points
  });

  test('MultiPolygon round-trips (list of polygons)', () async {
    final oneRing = [
      [0.0, 0.0],
      [1.0, 0.0],
      [1.0, 1.0],
    ];
    final dec = await roundTripColumn('MultiPolygon', [
      [
        [oneRing],
      ],
    ]);
    final mp = dec.valueAt(0) as List;
    expect(mp.length, equals(1)); // one polygon
  });
}
