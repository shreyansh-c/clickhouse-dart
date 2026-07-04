// Float32, Float64
// IEEE 754, little-endian.
import 'dart:typed_data';

import '../protocol/buffer.dart';
import '../protocol/reader.dart';
import 'column.dart';

class Float32Column extends Column<double> {
  @override
  final String name;
  final List<double> _data = [];

  Float32Column(this.name);

  @override
  String get type => 'Float32';
  @override
  int get rowCount => _data.length;

  @override
  Future<void> decode(ClickHouseReader reader, int rows) async {
    final bytes = await reader.readBytes(rows * 4);
    final bd = ByteData.sublistView(bytes);
    for (int i = 0; i < rows; i++) {
      _data.add(bd.getFloat32(i * 4, Endian.little));
    }
  }

  @override
  void encode(ClickHouseBuffer buffer) {
    final bd = ByteData(4);
    for (final v in _data) {
      bd.setFloat32(0, v, Endian.little);
      buffer.writeRaw(bd.buffer.asUint8List());
    }
  }

  @override
  double valueAt(int i) => _data[i];
  @override
  void reset() => _data.clear();
  @override
  void addValue(Object? value) {
    if (value == null) {
      _data.add(0.0);
    } else {
      _data.add((value as num).toDouble());
    }
  }
}

class Float64Column extends Column<double> {
  @override
  final String name;
  final List<double> _data = [];

  Float64Column(this.name);

  @override
  String get type => 'Float64';
  @override
  int get rowCount => _data.length;

  @override
  Future<void> decode(ClickHouseReader reader, int rows) async {
    final bytes = await reader.readBytes(rows * 8);
    final bd = ByteData.sublistView(bytes);
    for (int i = 0; i < rows; i++) {
      _data.add(bd.getFloat64(i * 8, Endian.little));
    }
  }

  @override
  void encode(ClickHouseBuffer buffer) {
    final bd = ByteData(8);
    for (final v in _data) {
      bd.setFloat64(0, v, Endian.little);
      buffer.writeRaw(bd.buffer.asUint8List());
    }
  }

  @override
  double valueAt(int i) => _data[i];
  @override
  void reset() => _data.clear();
  @override
  void addValue(Object? value) {
    if (value == null) {
      _data.add(0.0);
    } else {
      _data.add((value as num).toDouble());
    }
  }
}
