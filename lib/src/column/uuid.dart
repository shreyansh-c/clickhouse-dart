// UUID — 16 bytes per row.
// ClickHouse stores UUID as two little-endian UInt64 values.

import 'dart:typed_data';

import '../protocol/buffer.dart';
import '../protocol/reader.dart';
import 'column.dart';

class UUIDColumn extends Column<String> {
  @override
  final String name;

  final List<Uint8List> _data = [];

  UUIDColumn(this.name);

  @override
  String get type => 'UUID';
  @override
  int get rowCount => _data.length;

  @override
  Future<void> decode(ClickHouseReader reader, int rows) async {
    for (int i = 0; i < rows; i++) {
      final wire = await reader.readBytes(16);
      _data.add(_fromWire(wire));
    }
  }

  @override
  void encode(ClickHouseBuffer buffer) {
    for (final uuid in _data) {
      buffer.writeRaw(_toWire(uuid));
    }
  }

  @override
  String valueAt(int i) => _format(_data[i]);
  @override
  void reset() => _data.clear();

  @override
  void addValue(Object? value) {
    if (value == null) {
      _data.add(Uint8List(16));
    } else if (value is Uint8List) {
      _data.add(value);
    } else {
      _data.add(_parseString(value as String));
    }
  }

  static Uint8List _parseString(String s) {
    final hex = s.replaceAll('-', '');
    final bytes = Uint8List(16);
    for (int i = 0; i < 16; i++) {
      bytes[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return bytes;
  }

  static Uint8List _fromWire(Uint8List wire) {
    final out = Uint8List(16);
    for (int i = 0; i < 8; i++) {
      out[i] = wire[7 - i];
    }
    for (int i = 0; i < 8; i++) {
      out[8 + i] = wire[15 - i];
    }
    return out;
  }

  static Uint8List _toWire(Uint8List rfc) {
    final out = Uint8List(16);
    for (int i = 0; i < 8; i++) {
      out[i] = rfc[7 - i];
    }
    for (int i = 0; i < 8; i++) {
      out[8 + i] = rfc[15 - i];
    }
    return out;
  }

  static String _format(Uint8List b) {
    final hex = b.map((e) => e.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-'
        '${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-'
        '${hex.substring(16, 20)}-'
        '${hex.substring(20)}';
  }
}
