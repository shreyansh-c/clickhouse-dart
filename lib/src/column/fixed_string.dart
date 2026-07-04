// FixedString(N) — each row is exactly N raw bytes.

import 'dart:convert';
import 'dart:typed_data';

import '../protocol/buffer.dart';
import '../protocol/reader.dart';
import 'column.dart';

class FixedStringColumn extends Column<Uint8List> {
  @override
  final String name;

  final int size;
  final List<Uint8List> _data = [];

  FixedStringColumn(this.name, this.size);

  static FixedStringColumn parse(String typeName, String columnName) {
    final n = int.parse(typeName.substring('FixedString('.length, typeName.length - 1));
    return FixedStringColumn(columnName, n);
  }

  @override
  String get type => 'FixedString($size)';
  @override
  int get rowCount => _data.length;

  @override
  Future<void> decode(ClickHouseReader reader, int rows) async {
    for (int i = 0; i < rows; i++) {
      _data.add(await reader.readBytes(size));
    }
  }

  @override
  void encode(ClickHouseBuffer buffer) {
    for (final b in _data) {
      buffer.writeRaw(b);
    }
  }

  @override
  Uint8List valueAt(int i) => _data[i];
  @override
  void reset() => _data.clear();

  @override
  void addValue(Object? value) {
    final padded = Uint8List(size);
    if (value == null) {
      // zero bytes
    } else if (value is Uint8List) {
      final len = value.length < size ? value.length : size;
      padded.setRange(0, len, value);
    } else if (value is String) {
      final encoded = utf8.encode(value);
      final len = encoded.length < size ? encoded.length : size;
      padded.setRange(0, len, encoded);
    }
    _data.add(padded);
  }
}
