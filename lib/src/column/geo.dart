// Point — two consecutive Float64 (lon, lat), 16 bytes per row.
// Ring / LineString / Polygon / MultiLineString / MultiPolygon are Array-based
// and handled in the registry as Array(Point), Array(Ring), etc.

import 'dart:typed_data';

import '../protocol/buffer.dart';
import '../protocol/reader.dart';
import 'column.dart';

/// ClickHouse Point type: stored as two consecutive Float64 (lon, lat).
/// valueAt returns [lon, lat] as a two-element List of double.
class PointColumn extends Column {
  @override
  final String name;

  // Each point = [lon, lat].
  final List<List<double>> _data = [];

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
      final lon = bd.getFloat64(i * 16, Endian.little);
      final lat = bd.getFloat64(i * 16 + 8, Endian.little);
      _data.add([lon, lat]);
    }
  }

  @override
  void encode(ClickHouseBuffer buffer) {
    final bd = ByteData(16);
    for (final point in _data) {
      bd.setFloat64(0, point[0], Endian.little);
      bd.setFloat64(8, point[1], Endian.little);
      buffer.writeRaw(bd.buffer.asUint8List());
    }
  }

  @override
  List<double> valueAt(int i) => _data[i];

  @override
  void reset() => _data.clear();

  @override
  void addValue(dynamic value) {
    if (value == null) {
      _data.add([0.0, 0.0]);
    } else if (value is List) {
      _data.add([
        (value[0] as num).toDouble(),
        (value[1] as num).toDouble(),
      ]);
    } else {
      throw ArgumentError('Expected List<num> for Point, got ${value.runtimeType}');
    }
  }
}
