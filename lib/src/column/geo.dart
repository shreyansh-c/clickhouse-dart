// Point — two consecutive Float64 (lon, lat), 16 bytes per row.
// Ring / LineString / Polygon / MultiLineString / MultiPolygon are Array-based
// and handled in the registry as Array(Point), Array(Ring), etc. — so they
// surface as (nested) lists of [GeoPoint].

import 'dart:typed_data';

import '../protocol/buffer.dart';
import '../protocol/reader.dart';
import 'column.dart';

/// A geographic point as a named record: `(lon: …, lat: …)`.
/// Access the coordinates with `p.lon` / `p.lat`.
typedef GeoPoint = ({double lon, double lat});

/// ClickHouse Point type: two consecutive Float64 (lon, lat). `valueAt` returns
/// a [GeoPoint] record.
class PointColumn extends Column<GeoPoint> {
  @override
  final String name;

  final List<GeoPoint> _data = [];

  PointColumn(this.name);

  @override
  String get type => 'Point';

  @override
  int get rowCount => _data.length;

  @override
  Future<void> decode(ClickHouseReader reader, int rows) async {
    final bytes = await reader.readBytes(rows * 16);
    final bd = ByteData.sublistView(bytes);
    for (int i = 0; i < rows; i++) {
      _data.add((
        lon: bd.getFloat64(i * 16, Endian.little),
        lat: bd.getFloat64(i * 16 + 8, Endian.little),
      ));
    }
  }

  @override
  void encode(ClickHouseBuffer buffer) {
    final bd = ByteData(16);
    for (final point in _data) {
      bd.setFloat64(0, point.lon, Endian.little);
      bd.setFloat64(8, point.lat, Endian.little);
      buffer.writeRaw(bd.buffer.asUint8List());
    }
  }

  @override
  GeoPoint valueAt(int i) => _data[i];

  @override
  void reset() => _data.clear();

  // Accepts a [GeoPoint] / any `(lon, lat)` record (positional or named) or a
  // two-element `[lon, lat]` list (back-compat).
  @override
  void addValue(Object? value) {
    switch (value) {
      case null:
        _data.add((lon: 0.0, lat: 0.0));
      case (final num lon, final num lat):
        _data.add((lon: lon.toDouble(), lat: lat.toDouble()));
      case (lon: final num lon, lat: final num lat):
        _data.add((lon: lon.toDouble(), lat: lat.toDouble()));
      case final List l when l.length >= 2:
        _data.add(
            (lon: (l[0] as num).toDouble(), lat: (l[1] as num).toDouble()));
      default:
        throw ArgumentError('Expected a (lon, lat) record or [lon, lat] list '
            'for Point, got ${value.runtimeType}');
    }
  }
}
