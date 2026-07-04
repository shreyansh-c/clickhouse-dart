// Polygon, MultiPolygon). Consolidated into one file with per-type groups.
import 'package:clickhouse_dart/clickhouse_dart.dart';
import 'package:test/test.dart';

import '_support/test_env.dart';

void main() {
  late ClickHouseConnection conn;

  setUpAll(() async {
    await requireServer();
    conn = await getNativeConnection();
  });
  tearDownAll(() async => conn.close());

  test('Point literal returns [lon, lat]', () async {
    final rows = await conn.query("SELECT CAST((1.5, 2.5), 'Point') AS p");
    await rows.next();
    final p = rows.valueAt(0) as GeoPoint;
    await rows.close();
    expect(p.lon, closeTo(1.5, 1e-9));
    expect(p.lat, closeTo(2.5, 1e-9));
  });

  test('Point round-trip via table', () async {
    await withTable(conn, 'test_point',
        'CREATE TABLE test_point (p Point) ENGINE = Memory', () async {
      await conn.exec('INSERT INTO test_point VALUES ((3.14, 2.71))');
      final rows = await conn.query('SELECT p FROM test_point');
      await rows.next();
      final p = rows.valueAt(0) as GeoPoint;
      await rows.close();
      expect(p.lon, closeTo(3.14, 1e-6));
      expect(p.lat, closeTo(2.71, 1e-6));
    });
  });

  test('Ring is a list of points', () async {
    await withTable(conn, 'test_ring',
        'CREATE TABLE test_ring (r Ring) ENGINE = Memory', () async {
      await conn.exec(
          'INSERT INTO test_ring VALUES ([(0,0),(1,0),(1,1),(0,1),(0,0)])');
      final rows = await conn.query('SELECT r FROM test_ring');
      await rows.next();
      final ring = rows.valueAt(0) as List;
      await rows.close();
      expect(ring.length, equals(5));
      expect((ring[0] as GeoPoint).lon, closeTo(0.0, 1e-9));
    });
  });

  test('LineString is a list of points', () async {
    try {
      await withTable(conn, 'test_ls',
          'CREATE TABLE test_ls (l LineString) ENGINE = Memory', () async {
        await conn.exec('INSERT INTO test_ls VALUES ([(0,0),(1,1),(2,2)])');
        final rows = await conn.query('SELECT l FROM test_ls');
        await rows.next();
        final ls = rows.valueAt(0) as List;
        await rows.close();
        expect(ls.length, equals(3));
      });
    } on ClickHouseException catch (e) {
      // LineString was added after 24.3 — skip on servers that lack it.
      if (e.message.contains('Unknown data type family')) {
        markTestSkipped('LineString unsupported on this server: ${e.message}');
      } else {
        rethrow;
      }
    }
  });

  test('Polygon is a list of rings', () async {
    await withTable(conn, 'test_poly',
        'CREATE TABLE test_poly (p Polygon) ENGINE = Memory', () async {
      await conn.exec('INSERT INTO test_poly VALUES '
          '([[(0,0),(10,0),(10,10),(0,10),(0,0)],[(4,4),(6,4),(6,6),(4,6),(4,4)]])');
      final rows = await conn.query('SELECT p FROM test_poly');
      await rows.next();
      final poly = rows.valueAt(0) as List;
      await rows.close();
      expect(poly.length, equals(2));
      expect((poly[0] as List).length, equals(5));
    });
  });

  test('MultiPolygon is a list of polygons', () async {
    await withTable(conn, 'test_mpoly',
        'CREATE TABLE test_mpoly (mp MultiPolygon) ENGINE = Memory', () async {
      await conn.exec('INSERT INTO test_mpoly VALUES '
          '([[[(0,0),(1,0),(1,1),(0,1),(0,0)]],[[(2,2),(3,2),(3,3),(2,3),(2,2)]]])');
      final rows = await conn.query('SELECT mp FROM test_mpoly');
      await rows.next();
      final mp = rows.valueAt(0) as List;
      await rows.close();
      expect(mp.length, equals(2));
    });
  });
}
