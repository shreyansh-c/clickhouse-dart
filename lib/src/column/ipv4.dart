// IPv4 — 4 bytes little-endian UInt32 in network byte order → dotted-decimal String.

import 'dart:typed_data';

import '../protocol/buffer.dart';
import '../protocol/reader.dart';
import 'column.dart';

class IPv4Column extends Column<String> {
  @override
  final String name;
  final List<String> _data = [];

  IPv4Column(this.name);

  @override
  String get type => 'IPv4';
  @override
  int get rowCount => _data.length;

  @override
  Future<void> decode(ClickHouseReader reader, int rows) async {
    final bytes = await reader.readBytes(rows * 4);
    final bd = ByteData.sublistView(bytes);
    for (int i = 0; i < rows; i++) {
      // wire: uint32 LE; value is IP in network byte order
      final v = bd.getUint32(i * 4, Endian.little);
      final a = (v >>> 24) & 0xFF;
      final b = (v >>> 16) & 0xFF;
      final c = (v >>> 8) & 0xFF;
      final d = v & 0xFF;
      _data.add('$a.$b.$c.$d');
    }
  }

  @override
  void encode(ClickHouseBuffer buffer) {
    for (final ip in _data) {
      final parts = ip.split('.');
      final v = (int.parse(parts[0]) << 24) |
          (int.parse(parts[1]) << 16) |
          (int.parse(parts[2]) << 8) |
          int.parse(parts[3]);
      buffer.writeInt32(v);
    }
  }

  @override
  String valueAt(int i) => _data[i];
  @override
  void reset() => _data.clear();
  @override
  void addValue(Object? value) => _data.add((value as String?) ?? '0.0.0.0');
}
